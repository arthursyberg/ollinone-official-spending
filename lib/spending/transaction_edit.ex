defmodule Spending.TransactionEdit do
  @moduledoc """
  What a User decided about one Transaction, apart from what its source said
  (`Spending.Transaction`), so that a sync can't undo it. There is one at most,
  from the User the Account belongs to. A nil field, or no edit at all, means
  that they decided nothing about it. No tags, as `[]`, is something decided.

  Without a Category it has the guessed one. `category_at` is when they chose it,
  as `Spending.Categorizing` learns from the latest.

  `merchant` is what they renamed it to. One in a Manual Account never has it:
  its `description` is theirs already.

  `splits` (`Spending.Split`) are parts for other Categories. `refund_chosen` is
  whether they said what it pays back: `refund_of`, or nothing. `no_transfer` is
  that they said it is no Transfer, and `transfer_to`, on a Debit, the Credit that
  they said it became.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Category, Clock, Money, Split, Transaction}

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "transaction_edits" do
    belongs_to :transaction, Transaction, primary_key: true
    belongs_to :category, Category
    field :category_at, :utc_datetime_usec
    field :merchant, :string
    field :note, :string
    field :tags, {:array, :string}
    field :refund_chosen, :boolean, default: false
    belongs_to :refund_of, Transaction
    field :no_transfer, :boolean, default: false
    belongs_to :transfer_to, Transaction

    has_many :splits, Split,
      foreign_key: :transaction_id,
      references: :transaction_id,
      preload_order: [asc: :position, asc: :id],
      on_replace: :delete

    # As a form has them. `all` is whether the name is for all with the same one.
    field :tags_text, :string, virtual: true
    field :name, :string, virtual: true
    field :all, :boolean, virtual: true, default: false
  end

  @doc """
  What a User fills in for any Transaction, which has its `account`. Whether the
  splits fit is up to `check_splits/2`, once the amount is known.
  """
  def changeset(edit, params, transaction) do
    wrong = gettext("Choose one from the list")

    %{edit | tags_text: Enum.join(edit.tags || [], ", "), splits: shown_splits(edit, transaction)}
    |> cast(params, [:category_id, :note, :tags_text], message: fn _, _ -> wrong end)
    # The cast takes any text for an id.
    |> validate_change(:category_id, fn field, id ->
      if Ecto.UUID.cast(id) == :error, do: [{field, wrong}], else: []
    end)
    |> put_category_at()
    |> validate_length(:note, max: 2000, message: too_long())
    |> validate_tags(:tags_text)
    |> put_tags()
    |> cast_assoc(:splits,
      with: &Split.changeset(&1, &2, &3, transaction.account.currency),
      sort_param: :splits_sort,
      drop_param: :splits_drop
    )
    |> foreign_key_constraint(:category_id, message: wrong)
  end

  # With as much as there is for each, which is less if the bank lowered the amount.
  defp shown_splits(%{splits: splits}, transaction) when is_list(splits) do
    {splits, _} =
      Enum.map_reduce(splits, Decimal.abs(transaction.amount), fn split, left ->
        amount = Decimal.min(split.amount, left)
        text = Money.plain(amount, transaction.account.currency)
        {%{split | amount: amount, amount_text: text}, Decimal.sub(left, amount)}
      end)

    splits
  end

  defp shown_splits(_edit, _transaction), do: []

  @doc "Refuses splits that come to more than the Transaction's `amount`."
  def check_splits(changeset, amount) do
    splits = get_assoc(changeset, :splits, :struct)
    sum = for %{amount: %Decimal{} = a} <- splits, reduce: 0, do: (sum -> Decimal.add(sum, a))

    if Decimal.gt?(sum, Decimal.abs(amount)),
      do: add_error(changeset, :splits, too_much()),
      else: changeset
  end

  def too_much, do: gettext("The parts come to more than the whole amount")

  @doc "`changeset/3` for one from a bank, with its new name too."
  def bank_changeset(edit, transaction, params) do
    %{edit | name: Transaction.name(transaction)}
    |> changeset(params, transaction)
    |> check_splits(transaction.amount)
    |> cast(params, [:name, :all])
    |> validate_name(:name)
  end

  defp put_category_at(changeset) do
    case fetch_change(changeset, :category_id) do
      {:ok, id} -> put_change(changeset, :category_at, category_at(id))
      :error -> changeset
    end
  end

  @doc "The `category_at` that goes with a newly chosen Category, or with none."
  def category_at(id), do: if(id, do: Clock.now())

  defp put_tags(changeset) do
    case fetch_change(changeset, :tags_text) do
      {:ok, text} -> put_change(changeset, :tags, read_tags(text))
      :error -> changeset
    end
  end

  def validate_name(changeset, field),
    do: validate_length(changeset, field, max: 200, message: too_long())

  def validate_tags(changeset, field) do
    changeset
    |> validate_length(field, max: 500, message: too_long())
    |> validate_change(field, fn field, text ->
      if Enum.any?(read_tags(text), &(String.length(&1) > 50)),
        do: [{field, too_long()}],
        else: []
    end)
  end

  defp too_long, do: gettext("This is too long")

  @doc "The tags in a text with commas between them."
  def read_tags(text) do
    (text || "")
    |> String.split(",")
    |> Enum.map(&(&1 |> String.split() |> Enum.join(" ")))
    |> Enum.reject(&(&1 == ""))
    |> add_tags([])
  end

  @doc "Tags with others after them. Upper and lower case make no difference."
  def add_tags(more, tags), do: Enum.uniq_by(tags ++ more, &String.downcase/1)

  @doc "Tags without some."
  def remove_tags(tags, gone) do
    gone = Enum.map(gone, &String.downcase/1)
    Enum.reject(tags, &(String.downcase(&1) in gone))
  end
end
