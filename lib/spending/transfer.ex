defmodule Spending.Transfer do
  @moduledoc """
  That a Transaction and another are the two sides of a Transfer: what their User
  said, which is `chosen`, or else what `Spending.Transfers` guessed. Each side
  has a row. Read only, from the view `transfers`, which holds everyone's: start
  from `Spending.Access.transfers/1`.
  """
  use Ecto.Schema
  alias Spending.Transaction

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "transfers" do
    belongs_to :transaction, Transaction, primary_key: true
    belongs_to :other, Transaction
    field :chosen, :boolean
  end
end
