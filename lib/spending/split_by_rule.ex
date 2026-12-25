defmodule Spending.SplitByRule do
  @moduledoc """
  A part of a Transaction that a Rule took off for another Category. It counts
  until the User decides about the splits (`Spending.Split`).
  """
  use Ecto.Schema
  alias Spending.{Category, Transaction}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "splits_by_rule" do
    belongs_to :transaction, Transaction
    belongs_to :category, Category
    field :position, :integer
    field :amount, :decimal
  end
end
