defmodule Spending.GoalAccount do
  @moduledoc "That an Account counts toward a Goal. See `Spending.Goals`."
  use Ecto.Schema
  alias Spending.{Account, Goal}

  @primary_key false
  @foreign_key_type :binary_id
  schema "goal_accounts" do
    belongs_to :goal, Goal, primary_key: true
    belongs_to :account, Account, primary_key: true
  end
end
