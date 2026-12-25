defmodule Spending.HiddenTransaction do
  @moduledoc """
  That only its User sees a Transaction: they hid it, or it would give a Hidden one
  away, as what pays it back, the other side of a Transfer, or what may be either of
  those. Read only, from the view `hidden_transactions`, which holds everyone's.
  `Spending.Access` keeps these from everybody else.
  """
  use Ecto.Schema
  alias Spending.Transaction

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "hidden_transactions" do
    belongs_to :transaction, Transaction, primary_key: true
  end
end
