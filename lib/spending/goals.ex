defmodule Spending.Goals do
  @moduledoc """
  What a User saves for. How far each Goal is, and what to set aside this month, is
  worked out by the pure `Spending.GoalPlan`.

  Only the User's own Accounts count, never one that is shared with them: its money
  may count toward a Goal of its owner's, which nobody may know.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Account,
    Accounts,
    Clock,
    Goal,
    GoalAccount,
    GoalPlan,
    Money,
    Month,
    Repo,
    TimeZone,
    Transaction,
    User,
    UserLock
  }

  @doc "The User's Goals in their order with how far each is, what this month asks for, by currency, and the Accounts they cover."
  @spec plan(User.t()) :: %{
          goals: [GoalPlan.t()],
          this_month: GoalPlan.this_month(),
          accounts: %{String.t() => Account.t()}
        }
  def plan(user) do
    today = TimeZone.today(user)
    month = Month.of(user, today)
    goals = user |> Access.goals() |> in_order() |> Repo.all() |> with_accounts()
    chosen = Enum.flat_map(goals, & &1.account_ids)
    accounts = if chosen == [], do: [], else: Accounts.list_own(user)
    accounts = Enum.filter(accounts, &(&1.id in chosen))
    currencies = Map.new(accounts, &{&1.id, &1.currency})

    # A bank may come to report another currency.
    goals =
      for goal <- goals,
          do: %{
            goal
            | account_ids: Enum.filter(goal.account_ids, &(currencies[&1] == goal.currency))
          }

    now = Map.new(accounts, &{&1.id, &1.balance})
    since = since(Map.keys(now), month.first)
    before = Map.new(now, fn {id, balance} -> {id, less(balance, since[id])} end)

    goals
    |> GoalPlan.plan(now, before, &months(user, month, today, &1))
    |> Map.put(:accounts, Map.new(accounts, &{&1.id, &1}))
  end

  defp less(balance, nil), do: balance

  defp less(balance, amount) do
    Money.every_digit(fn -> Decimal.sub(balance, amount) end)
  end

  # What came and went since that day, by Account
  defp since(account_ids, day) do
    from(t in Transaction,
      where: t.account_id in ^account_ids and is_nil(t.dropped_at) and t.date >= ^day,
      group_by: t.account_id,
      select: {t.account_id, sum(t.amount)}
    )
    |> Repo.all()
    |> Map.new()
  end

  # How many of the User's months begin before the date, from this one on
  defp months(user, month, today, date) do
    unless Date.before?(date, month.first) do
      last = Month.of(user, Enum.max([Date.add(date, -1), today], Date)).first
      (last.year - month.first.year) * 12 + last.month - month.first.month + 1
    end
  end

  def get!(user, id) do
    [goal] = with_accounts([Access.goal!(user, id)])
    goal
  end

  defp in_order(goals), do: order_by(goals, [g], [g.position, g.id])

  # In the order of the Accounts elsewhere
  defp with_accounts(goals) do
    accounts =
      from g in GoalAccount,
        join: a in assoc(g, :account),
        order_by: [a.inserted_at, a.id]

    for goal <- Repo.preload(goals, accounts: accounts),
        do: %{goal | account_ids: Enum.map(goal.accounts, & &1.account_id)}
  end

  @doc "A Goal to fill in, in the currency of the User's first Account."
  def new([]), do: %Goal{currency: "USD"}
  def new([%Account{currency: currency} | _]), do: %Goal{currency: currency}

  @doc """
  The User's own Accounts that may count toward the Goal. A card or a loan holds no
  savings, but one that already counts is there to be taken out.
  """
  def accounts(user, goal) do
    user
    |> Accounts.list_own()
    |> Enum.filter(&(not Account.owing?(&1) or &1.id in goal.account_ids))
  end

  def change(user, goal, accounts, params \\ %{}),
    do: Goal.changeset(goal, params, accounts, TimeZone.today(user))

  @doc "Adds the Goal, after the others, or changes it."
  @spec save(User.t(), Goal.t(), map) :: {:ok, Goal.t()} | {:error, Ecto.Changeset.t()}
  def save(user, goal, params) do
    Repo.transact(fn ->
      UserLock.hold!(user.id)

      goal =
        if goal.id,
          do: get!(user, goal.id),
          else: %{goal | user_id: user.id, inserted_at: Clock.now()}

      changeset = change(user, goal, accounts(user, goal), params)

      changeset =
        if goal.id do
          changeset
        else
          last = user |> Access.goals() |> Repo.aggregate(:max, :position)
          Ecto.Changeset.put_change(changeset, :position, (last || 0) + 1)
        end

      with {:ok, goal} <- Repo.insert_or_update(changeset) do
        Repo.delete_all(from g in GoalAccount, where: g.goal_id == ^goal.id)
        Repo.insert_all(GoalAccount, for(id <- goal.account_ids, do: row(goal.id, id)))
        {:ok, goal}
      end
    end)
  end

  defp row(goal_id, account_id), do: %{goal_id: goal_id, account_id: account_id}

  def delete!(user, id), do: user |> Access.goal!(id) |> Repo.delete!(allow_stale: true)

  @doc "Puts the Goal one place `:up` or `:down`."
  def move!(user, id, way) when way in [:up, :down] do
    {:ok, _} =
      Repo.transaction(fn ->
        UserLock.hold!(user.id)
        goal = Access.goal!(user, id)
        ids = user |> Access.goals() |> in_order() |> select([g], g.id) |> Repo.all()
        at = Enum.find_index(ids, &(&1 == goal.id))
        to = if way == :up, do: max(at - 1, 0), else: at + 1

        for {id, n} <-
              ids |> List.delete_at(at) |> List.insert_at(to, goal.id) |> Enum.with_index(1),
            do: Repo.update_all(from(g in Goal, where: g.id == ^id), set: [position: n])
      end)

    :ok
  end

  @doc "When two Accounts become one, what counted the one counts the other."
  def move_account(from_id, to_id) do
    goals = Repo.all(from g in GoalAccount, where: g.account_id == ^from_id, select: g.goal_id)
    Repo.insert_all(GoalAccount, Enum.map(goals, &row(&1, to_id)), on_conflict: :nothing)
  end
end
