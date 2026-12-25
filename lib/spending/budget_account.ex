defmodule Spending.BudgetAccount do
  @moduledoc "That a Budget covers an Account. See `Spending.Budgets`."
  use Ecto.Schema
  alias Spending.{Account, Budget}

  @primary_key false
  @foreign_key_type :binary_id
  schema "budget_accounts" do
    belongs_to :budget, Budget, primary_key: true
    belongs_to :account, Account, primary_key: true
  end
end
