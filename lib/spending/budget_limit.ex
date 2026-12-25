defmodule Spending.BudgetLimit do
  @moduledoc """
  What may go to a Category each month, by a Budget. It holds from the month that has
  the day `since` in it until the next one there is for that Category, so that changing
  it leaves what rolls over from earlier months as it was.
  """
  use Ecto.Schema
  alias Spending.{Budget, Category}

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id
  schema "budget_limits" do
    belongs_to :budget, Budget, primary_key: true
    belongs_to :category, Category, primary_key: true
    field :since, :date, primary_key: true
    field :amount, :decimal
  end
end
