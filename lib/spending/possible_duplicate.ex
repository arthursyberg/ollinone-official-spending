defmodule Spending.PossibleDuplicate do
  @moduledoc """
  Two Transactions of one Account that may be the same purchase: the bank no
  longer has `gone`, and `came` may be what it became. It is asked about until it
  is `answered`; as long as either one isn't there, it waits. `Spending.Sync`
  adds what `Spending.Matching` can't tell, and `Spending.Duplicates` answers.
  """
  use Ecto.Schema
  alias Spending.Transaction

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "possible_duplicates" do
    belongs_to :gone, Transaction, primary_key: true
    belongs_to :came, Transaction, primary_key: true
    field :answered, :boolean, default: false
  end
end
