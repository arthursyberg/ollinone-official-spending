defmodule Spending.TransactionPart do
  @moduledoc """
  What of a Transaction counts for which Category. Its parts always add up to its
  amount. The database works them out, in the view `transaction_parts` that
  anything by Category adds up: splits, and refunds that go back to the
  Categories of what they pay back, are already right there. Join it to
  `Spending.Access.transactions/2`, as it holds everyone's.

  `position` 0 is what the splits leave, with the Transaction's own Category. A
  part may be zero.
  """
  use Ecto.Schema
  alias Spending.{Category, Transaction}

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "transaction_parts" do
    belongs_to :transaction, Transaction, primary_key: true
    field :position, :integer, primary_key: true
    belongs_to :category, Category
    field :amount, :decimal
  end
end
