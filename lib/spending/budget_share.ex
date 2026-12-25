defmodule Spending.BudgetShare do
  @moduledoc "That a Budget's owner lets another User look at it. See `Spending.Budgets`."
  use Ecto.Schema
  alias Spending.{Budget, User}

  @primary_key false
  @foreign_key_type :binary_id
  schema "budget_shares" do
    belongs_to :budget, Budget, primary_key: true
    belongs_to :user, User, primary_key: true
    field :inserted_at, :utc_datetime_usec
  end
end
