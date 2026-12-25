defmodule Spending.Transaction do
  @moduledoc """
  One movement of money: `amount` is above zero for a Credit and below for a
  Debit. `date` is a plain date, without a time zone.

  These fields are what the Account's source says: for a Manual Account, what
  its User typed. What a User decides about it, such as its Category, is in its
  `edit` (`Spending.TransactionEdit`), so that a sync can't overwrite it. What
  Spending guesses (`Spending.Categorizing`) is in fields of its own: show
  `category/1`, never those.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset

  alias Spending.{
    Account,
    Category,
    HiddenTransaction,
    Money,
    PossibleDuplicate,
    Refund,
    SplitByRule,
    TransactionEdit,
    TransactionPart,
    Transfer
  }

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "transactions" do
    field :date, :date
    field :amount, :decimal
    field :description, :string
    # From a bank: the readable name Spending made of its text
    field :merchant, :string
    # From SimpleFIN: its id within the Account, and the times the bank sent
    field :source_id, :string
    field :pending, :boolean, default: false
    field :posted_at, :utc_datetime_usec
    field :transacted_at, :utc_datetime_usec
    # When the bank no longer had it (`Spending.Matching`), or its User said that it
    # is the same as another (`Spending.Duplicates`). Nobody sees one that is dropped.
    field :dropped_at, :utc_datetime_usec
    belongs_to :duplicate_of, __MODULE__
    has_many :may_have_become, PossibleDuplicate, foreign_key: :gone_id
    has_many :may_have_been, PossibleDuplicate, foreign_key: :came_id
    # The Category that is guessed, whether that is unsure, and the name it is from
    belongs_to :guessed_category, Category
    field :category_unsure, :boolean, default: false
    field :guessed_from, :string
    # What `Spending.Refunds` guessed it pays back, and what counts. Only the latter is loaded.
    belongs_to :guessed_refund_of, __MODULE__
    has_one :refund, Refund, foreign_key: :refund_id
    # What `Spending.Transfers` guessed a Debit became, and either side of what counts.
    # Only the latter is loaded.
    belongs_to :guessed_transfer_to, __MODULE__
    has_one :transfer, Transfer, foreign_key: :transaction_id
    # That it is kept from everyone but its User
    has_one :hiding, HiddenTransaction, foreign_key: :transaction_id
    # What Rules gave it (`Spending.Rules`). A Category is where the guessed one is.
    field :category_by_rule, :boolean, default: false
    field :merchant_by_rule, :string
    field :tags_by_rule, {:array, :string}
    field :ruled_from, :string
    has_many :splits_by_rule, SplitByRule, preload_order: [asc: :position, asc: :id]
    has_many :parts, TransactionPart, preload_order: [asc: :position]
    # The amount as a form has it
    field :direction, Ecto.Enum, values: [:debit, :credit], virtual: true, default: :debit
    field :amount_text, :string, virtual: true
    field :inserted_at, :utc_datetime_usec
    belongs_to :account, Account
    has_one :edit, TransactionEdit, on_replace: :update
  end

  @doc "What to call it: the name its User gave it, or else the readable one."
  def name(%__MODULE__{edit: %TransactionEdit{merchant: name}}) when name != nil, do: name
  def name(%__MODULE__{} = transaction), do: default_name(transaction)

  @doc "What it is called when its User hasn't renamed it."
  def default_name(transaction),
    do: transaction.merchant_by_rule || transaction.merchant || transaction.description

  @doc "Its tags: those its User decided on, or else those of a Rule."
  def tags(%__MODULE__{edit: %TransactionEdit{tags: tags}}) when tags != nil, do: tags
  def tags(%__MODULE__{} = transaction), do: transaction.tags_by_rule || []

  @doc "Whether only its User sees it. `:along` is that they didn't hide it, but it would give another away."
  @spec hidden(t) :: boolean | :along
  def hidden(%__MODULE__{edit: %TransactionEdit{hidden: true}}), do: true
  def hidden(%__MODULE__{hiding: %HiddenTransaction{}}), do: :along
  def hidden(%__MODULE__{}), do: false

  @doc """
  Its Category: the one its User chose, or else that of the purchase it pays
  back, or else the guessed one. If it is split, that of what is left.
  """
  def category(%__MODULE__{parts: [%TransactionPart{position: 0, category: category} | _]}),
    do: category

  def category(%__MODULE__{}), do: nil

  @doc "What of it is for which Category, which adds up to its amount. More than one if it is split."
  @spec parts(t) :: [TransactionPart.t()]
  def parts(%__MODULE__{parts: parts}) do
    case Enum.reject(parts, &Decimal.equal?(&1.amount, 0)) do
      [] -> Enum.take(parts, 1)
      parts -> parts
    end
  end

  @doc """
  What the App isn't sure of, which marks it To Review: its `:category`, which is
  guessed, or whether it is a `:duplicate`. It hardly matters what a Transfer was for.
  That is only for the one who can answer.
  """
  @spec to_review(t) :: [:category | :duplicate]
  def to_review(%__MODULE__{account: %Account{shared_by: "" <> _}}), do: []

  def to_review(%__MODULE__{edit: edit} = transaction) do
    category =
      transaction.category_unsure and transaction.refund == nil and
        transaction.transfer == nil and (edit == nil or edit.category_id == nil)

    duplicate = transaction.may_have_become != [] or transaction.may_have_been != []
    for {what, true} <- [category: category, duplicate: duplicate], do: what
  end

  @doc "What a User types for one in a Manual Account, whose `account` is loaded."
  def manual_changeset(transaction, params) do
    required = [:description, :amount_text, :direction, :date]

    transaction
    |> fill_form_fields()
    |> cast(params, required)
    |> cast_assoc(:edit, with: &TransactionEdit.changeset(&1, &2, transaction))
    |> put_edit()
    |> validate_required(required, message: gettext("Fill this in"))
    |> validate_length(:description, max: 200, message: gettext("This is too long"))
    |> validate_change(:date, fn :date, date ->
      if date.year in 1900..2999, do: [], else: [date: gettext("Check the year")]
    end)
    |> Money.cast_amount(:amount_text, :amount, transaction.account.currency)
    |> put_sign()
    |> check_splits()
  end

  defp check_splits(changeset) do
    case {changeset.changes, get_field(changeset, :amount)} do
      {%{edit: edit}, %Decimal{} = amount} ->
        %{
          changeset
          | changes: Map.put(changeset.changes, :edit, TransactionEdit.check_splits(edit, amount))
        }

      _ ->
        changeset
    end
  end

  # So that a form has one to show.
  defp put_edit(changeset) do
    if get_field(changeset, :edit),
      do: changeset,
      else:
        put_assoc(
          changeset,
          :edit,
          TransactionEdit.changeset(%TransactionEdit{}, %{}, changeset.data)
        )
  end

  defp fill_form_fields(%{amount: nil} = transaction), do: transaction

  defp fill_form_fields(%{amount: amount} = transaction) do
    %{
      transaction
      | direction: if(Decimal.negative?(amount), do: :debit, else: :credit),
        amount_text: Money.plain(amount, transaction.account.currency)
    }
  end

  defp put_sign(changeset) do
    amount = get_field(changeset, :amount)

    cond do
      changeset.errors[:amount_text] || !amount ->
        changeset

      Decimal.equal?(amount, 0) ->
        add_error(changeset, :amount_text, Money.above_zero())

      get_field(changeset, :direction) == :debit ->
        put_change(changeset, :amount, amount |> Decimal.abs() |> Decimal.negate())

      true ->
        put_change(changeset, :amount, Decimal.abs(amount))
    end
  end
end
