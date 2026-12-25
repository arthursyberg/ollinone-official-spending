defmodule Spending.Split do
  @moduledoc """
  A part of a Transaction that its User took off for another Category, in their
  `Spending.TransactionEdit`. What is left has the Transaction's own Category.

  `amount` has no sign. When a bank makes the Transaction smaller, there may be
  less for it than that: what counts is in `Spending.TransactionPart`.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Category, Money, TransactionEdit}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "splits" do
    belongs_to :edit, TransactionEdit, foreign_key: :transaction_id, references: :transaction_id
    belongs_to :category, Category
    field :position, :integer
    field :amount, :decimal
    field :amount_text, :string, virtual: true
  end

  def changeset(split, params, position, currency) do
    wrong = gettext("Choose one from the list")

    split
    |> cast(params, [:category_id, :amount_text], message: fn _, _ -> wrong end)
    # From 1, as 0 is what is left.
    |> put_change(:position, position + 1)
    |> validate_required(:category_id, message: wrong)
    |> validate_required(:amount_text, message: gettext("Fill this in"))
    |> validate_change(:category_id, fn field, id ->
      if Ecto.UUID.cast(id) == :error, do: [{field, wrong}], else: []
    end)
    |> Money.cast_amount(:amount_text, :amount, currency)
    |> put_amount(split.amount)
    |> foreign_key_constraint(:category_id, message: wrong)
  end

  # Also when it is what was shown, as that may be less than what is stored.
  defp put_amount(changeset, shown) do
    amount = get_field(changeset, :amount)

    cond do
      amount == nil or changeset.errors[:amount_text] -> changeset
      shown && Decimal.equal?(amount, shown) -> force_change(changeset, :amount, amount)
      Decimal.equal?(amount, 0) -> add_error(changeset, :amount_text, Money.above_zero())
      true -> changeset
    end
  end
end
