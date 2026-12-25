defmodule Spending.LastChange do
  @moduledoc """
  One Transaction in the last change a User made, and how it was `before`, so
  that they can undo it. `Spending.Edits` writes and reads these.
  """
  use Ecto.Schema
  alias Spending.{Transaction, User}

  @primary_key false
  @foreign_key_type :binary_id

  schema "last_changes" do
    belongs_to :user, User, primary_key: true
    belongs_to :transaction, Transaction, primary_key: true
    field :before, :map
  end
end
