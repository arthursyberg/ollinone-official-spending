defmodule Spending.Alert do
  @moduledoc """
  One problem that a User is told about. `Spending.Alerts` finds them, and
  `SpendingWeb.Alerts` says them in words.

  Stored is only which problem it is and whether its User `dismissed` it, never what it
  says: `about` has that, found again each time from what the User can see then.
  """
  use Ecto.Schema
  alias Spending.User

  @type t :: %__MODULE__{}

  # In the order in which they are shown. Those in `Spending.AlertSettings` can be turned off.
  @kinds [:connection, :below, :missed, :low, :budget, :due, :large, :rise, :new]

  def kinds, do: @kinds

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "alerts" do
    field :kind, Ecto.Enum, values: @kinds
    # Which one of its kind: an id, or the day that one about a bill is about
    field :subject, :string
    # For one about a bill, which has no id: those it was found from
    field :transaction_ids, {:array, :binary_id}, default: []
    field :dismissed, :boolean, default: false
    field :about, :map, virtual: true
    belongs_to :user, User
  end
end
