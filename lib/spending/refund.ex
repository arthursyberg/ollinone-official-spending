defmodule Spending.Refund do
  @moduledoc """
  That a Credit pays back a purchase: what its User said, or else what
  `Spending.Refunds` guessed. Read only, from the view `refunds`, which holds
  everyone's.
  """
  use Ecto.Schema
  alias Spending.Transaction

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "refunds" do
    belongs_to :refund, Transaction, primary_key: true
    belongs_to :purchase, Transaction
  end
end
