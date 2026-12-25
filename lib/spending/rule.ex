defmodule Spending.Rule do
  @moduledoc """
  A User's own instruction for the Transactions that match it. Only they ever see it.

  It matches those that fit all it says: `merchant` is the name before anyone
  renamed it, `text` is anywhere in that or in the bank's text, `min_amount` and
  `max_amount` have no sign and are in the currency of each one's Account, and
  `direction` is which way the money went. It sets `category`, `tags`, the name
  `new_name`, and `splits`. What is nil, or no splits, it says nothing about.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Account, Category, Money, RuleSplit, TransactionEdit, User}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  @matches [:merchant, :text, :direction, :min_text, :max_text, :account_id]
  @sets [:category_id, :tags, :new_name]

  schema "rules" do
    belongs_to :user, User
    # The lowest comes first.
    field :position, :integer
    field :merchant, :string
    field :text, :string
    field :direction, Ecto.Enum, values: [:debit, :credit]
    field :min_amount, :decimal
    field :max_amount, :decimal
    belongs_to :account, Account
    belongs_to :category, Category
    field :tags, {:array, :string}
    field :new_name, :string

    has_many :splits, RuleSplit,
      preload_order: [asc: :position, asc: :id],
      on_replace: :delete

    # As a form has them
    field :min_text, :string, virtual: true
    field :max_text, :string, virtual: true
    field :tags_text, :string, virtual: true
  end

  @doc "What a User fills in. `currency` says how amounts are written."
  def changeset(rule, params, currency) do
    wrong = gettext("Choose one from the list")
    long = gettext("This is too long")

    fields = ~w(merchant text direction account_id category_id new_name min_text max_text
                tags_text)a

    rule
    |> fill_form_fields(currency)
    |> cast(params, fields, message: fn _, _ -> wrong end)
    |> update_change(:merchant, &trim/1)
    |> update_change(:text, &trim/1)
    |> update_change(:new_name, &trim/1)
    |> validate_length(:merchant, max: 200, message: long)
    |> validate_length(:text, max: 200, message: long)
    |> TransactionEdit.validate_name(:new_name)
    |> TransactionEdit.validate_tags(:tags_text)
    |> validate_id(:category_id, wrong)
    |> validate_id(:account_id, wrong)
    |> put_amount(:min_text, :min_amount, currency)
    |> put_amount(:max_text, :max_amount, currency)
    |> check_range()
    |> put_tags()
    |> cast_assoc(:splits,
      with: &RuleSplit.changeset/3,
      sort_param: :splits_sort,
      drop_param: :splits_drop
    )
    |> check_splits()
    |> check_says_something()
    |> foreign_key_constraint(:category_id, message: wrong)
    |> foreign_key_constraint(:account_id, message: wrong)
  end

  defp trim(text), do: text && String.trim(text)

  defp fill_form_fields(rule, currency) do
    %{
      rule
      | min_text: rule.min_amount && Money.plain(rule.min_amount, currency),
        max_text: rule.max_amount && Money.plain(rule.max_amount, currency),
        tags_text: Enum.join(rule.tags || [], ", ")
    }
  end

  # The cast takes any text for an id.
  defp validate_id(changeset, field, message) do
    validate_change(changeset, field, fn field, id ->
      if Ecto.UUID.cast(id) == :error, do: [{field, message}], else: []
    end)
  end

  defp put_amount(changeset, from, to, currency) do
    if get_field(changeset, from),
      do: Money.cast_amount(changeset, from, to, currency),
      else: put_change(changeset, to, nil)
  end

  defp check_range(changeset) do
    with %Decimal{} = min <- get_field(changeset, :min_amount),
         %Decimal{} = max <- get_field(changeset, :max_amount),
         true <- Decimal.gt?(min, max) do
      add_error(changeset, :max_text, gettext("Write at least as much as the lowest amount"))
    else
      _ -> changeset
    end
  end

  defp put_tags(changeset) do
    case changeset |> get_field(:tags_text) |> TransactionEdit.read_tags() do
      [] -> put_change(changeset, :tags, nil)
      tags -> put_change(changeset, :tags, tags)
    end
  end

  defp check_splits(changeset) do
    if changeset |> get_assoc(:splits, :struct) |> Enum.map(&(&1.percent || 0)) |> Enum.sum() >
         100,
       do: add_error(changeset, :splits, too_much()),
       else: changeset
  end

  def too_much, do: gettext("The parts come to more than 100 percent")

  # An amount that can't be read is something too.
  defp check_says_something(changeset) do
    changeset =
      if Enum.any?(@matches, &(get_field(changeset, &1) || changeset.errors[&1])),
        do: changeset,
        else:
          add_error(changeset, :merchant, gettext("Fill in at least one thing it should match"))

    if Enum.any?(@sets, &get_field(changeset, &1)) or get_assoc(changeset, :splits) != [],
      do: changeset,
      else: add_error(changeset, :category_id, gettext("Choose what to change"))
  end
end
