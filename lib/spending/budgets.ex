defmodule Spending.Budgets do
  @moduledoc """
  A User's Budgets, with how far each is this month. What each comes to is worked out by
  the pure `Spending.BudgetPlan`, from `Spending.Totals.by_category/3`.

  A Budget covers any Accounts that its owner sees and picks, also one that is shared with
  them. Its months are its owner's.

  They can share it with Users they name. Those see its limits and what each one comes to,
  also from Accounts that aren't shared with them, and nothing else: not which Accounts
  they are, no Transaction, nor what came in. What is Hidden from others counts only for
  the owner, and neither do suggestions have it, as a limit is there for all to see. What
  is in an Account of a third User counts only for those who see that Account too. So a
  limit that one purchase alone counts for does show what it cost, unless it is Hidden,
  which the page where a Budget is shared says.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Accounts,
    Budget,
    BudgetAccount,
    BudgetLimit,
    BudgetPlan,
    BudgetShare,
    Categories,
    Category,
    Clock,
    Money,
    Month,
    Repo,
    Sharing,
    TimeZone,
    Totals,
    Updates,
    User,
    UserLock
  }

  # Suggestions are from this many past months.
  @past 3

  @doc "Every Budget the User can see, their own first, with how far each is this month."
  @spec list(User.t()) :: [BudgetPlan.t()]
  def list(user) do
    budgets =
      user
      |> Access.budgets()
      |> Repo.all()
      |> Repo.preload([:user, :accounts, :limits, :shares])
      |> Enum.sort_by(
        &{&1.shared_by != nil, DateTime.to_unix(&1.inserted_at, :microsecond), &1.id}
      )

    categories = if budgets == [], do: %{}, else: categories()

    for budget <- budgets do
      # A Category may have been deleted since they were read.
      limits = Enum.filter(budget.limits, &is_map_key(categories, &1.category_id))
      plan(%{budget | limits: limits}, user, categories)
    end
  end

  defp plan(budget, viewer, categories) do
    owner = budget.user
    shown_to = if owner.id != viewer.id, do: viewer
    selection = %{accounts: Enum.map(budget.accounts, & &1.account_id), currency: budget.currency}

    net = fn period ->
      for {id, totals} <-
            Totals.by_category(owner, Map.put(selection, :period, period), shown_to),
          into: %{},
          do: {id, net(totals)}
    end

    month = this_month(owner)
    plan = BudgetPlan.plan(budget, month, &Month.of(owner, &1), categories, net)
    if shown_to, do: %{plan | to_assign: nil}, else: plan
  end

  # Without what only moved between Accounts
  defp net(totals), do: Money.every_digit(fn -> Decimal.sub(totals.in.rest, totals.out.rest) end)

  defp this_month(user), do: Month.of(user, TimeZone.today(user))
  defp categories, do: Category |> Repo.all() |> Repo.preload(:parent) |> Map.new(&{&1.id, &1})

  @doc "The User's own Budget, as a form shows it."
  @spec get!(User.t(), String.t()) :: Budget.t()
  def get!(user, id) do
    budget = user |> Access.budget!(id) |> Repo.preload([:accounts, :limits])
    month = this_month(user)

    amounts =
      for {id, rows} <- Enum.group_by(budget.limits, & &1.category_id),
          into: %{},
          do: {id, Money.plain(BudgetPlan.amount(rows, month), budget.currency)}

    %{
      budget
      | account_ids: Enum.map(budget.accounts, & &1.account_id),
        amounts: amounts,
        rolls: budget.rolls_since != nil
    }
  end

  @doc "The ids of the Accounts that a Budget of the User's own covers. None if there is no such one."
  @spec account_ids(User.t(), String.t()) :: [String.t()]
  def account_ids(user, id) do
    with {:ok, id} <- Ecto.UUID.cast(id) do
      Repo.all(
        from b in Access.own_budgets(user),
          join: a in assoc(b, :accounts),
          where: b.id == ^id,
          select: a.account_id
      )
    else
      :error -> []
    end
  end

  @doc "A Budget to fill in, over all the User counts as their own in the currency of their first Account."
  def new([]), do: %Budget{currency: "USD"}

  def new([%{currency: currency} | _] = accounts) do
    ids = for a <- accounts, a.counted and a.currency == currency, do: a.id
    %Budget{currency: currency, account_ids: ids}
  end

  def change(budget, accounts, params \\ %{}),
    do: Budget.changeset(budget, params, accounts, parents())

  defp parents, do: Repo.all(from c in Category, select: {c.id, c.parent_id}) |> Map.new()

  @doc "Adds the Budget or changes it. An amount that is new holds from this month on."
  @spec save(User.t(), Budget.t(), map) :: {:ok, Budget.t()} | {:error, Ecto.Changeset.t()}
  def save(user, budget, params) do
    Repo.transact(fn ->
      UserLock.hold!(user.id)
      Categories.keep_all()

      budget =
        if budget.id,
          do: get!(user, budget.id),
          else: %{budget | user_id: user.id, inserted_at: Clock.now()}

      month = this_month(user)
      changeset = change(budget, Accounts.list(user), params)
      rolls = Ecto.Changeset.get_field(changeset, :rolls)
      since = if rolls, do: budget.rolls_since || month.first

      with {:ok, budget} <-
             changeset
             |> Ecto.Changeset.put_change(:rolls_since, since)
             |> Repo.insert_or_update() do
        Repo.delete_all(from a in BudgetAccount, where: a.budget_id == ^budget.id)
        Repo.insert_all(BudgetAccount, for(id <- budget.account_ids, do: row(budget.id, id)))
        save_limits(budget.id, Budget.limits(changeset), month)
        {:ok, budget}
      end
    end)
    |> tap(fn
      {:ok, budget} -> budget.id |> member_ids() |> Sharing.tell()
      _ -> :ok
    end)
  end

  defp row(budget_id, account_id), do: %{budget_id: budget_id, account_id: account_id}

  defp save_limits(budget_id, limits, month) do
    of_budget = from l in BudgetLimit, where: l.budget_id == ^budget_id
    ids = Map.keys(limits)

    Repo.delete_all(
      from l in of_budget, where: l.category_id not in ^ids or l.since >= ^month.first
    )

    earlier = of_budget |> Repo.all() |> Enum.group_by(& &1.category_id)

    rows =
      for {id, amount} <- limits,
          not is_map_key(earlier, id) or
            not Decimal.equal?(BudgetPlan.amount(earlier[id], month), amount),
          do: %{budget_id: budget_id, category_id: id, since: month.first, amount: amount}

    Repo.insert_all(BudgetLimit, rows)
  end

  def delete!(user, id) do
    budget = Access.budget!(user, id)
    members = member_ids(budget.id)
    Repo.delete!(budget, allow_stale: true)
    Sharing.tell(members)
  end

  @doc """
  About what the User spent in a month on each Category with all that is in it, by its id:
  the average of the last three that have any Transactions, rounded up to a whole amount.
  """
  @spec suggest(User.t(), [String.t()], String.t()) :: %{String.t() => Decimal.t()}
  def suggest(_user, [], _currency), do: %{}

  def suggest(user, account_ids, currency) do
    months =
      this_month(user)
      |> Stream.iterate(&Month.before(user, &1))
      |> Enum.slice(1, @past)
      |> Enum.map(fn period ->
        selection = %{period: period, accounts: account_ids, currency: currency}
        for {id, t} <- Totals.by_category(user, selection, :others), into: %{}, do: {id, net(t)}
      end)

    # Before the first one with any, there was nothing here yet.
    months = months |> Enum.reverse() |> Enum.drop_while(&(&1 == %{}))

    Money.every_digit(fn ->
      parents = parents()

      for {id, _} <- parents,
          within = for({sub, parent} <- parents, id in [sub, parent], do: sub),
          spent =
            Enum.reduce(months, Decimal.new(0), &Decimal.sub(&2, BudgetPlan.sum(&1, within))),
          Decimal.positive?(spent),
          into: %{},
          do: {id, spent |> Decimal.div(length(months)) |> Decimal.round(0, :ceiling)}
    end)
  end

  # Sharing

  @doc "Whom the User shares their Budget with, by name."
  @spec members(User.t(), String.t()) :: [User.t()]
  def members(user, id) do
    budget = Access.budget!(user, id)

    Repo.all(
      from u in User,
        join: s in BudgetShare,
        on: s.user_id == u.id,
        where: s.budget_id == ^budget.id,
        order_by: [u.username, u.id]
    )
  end

  @doc "Shares the User's Budget with the one of that username. What can be wrong is as in `Spending.Sharing.share/3`."
  @spec share(User.t(), String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :empty | :unknown | :self | :already}
  def share(user, id, username) do
    budget = Access.budget!(user, id)

    with {:ok, member} <- Sharing.find(user, username) do
      row = %{budget_id: budget.id, user_id: member.id, inserted_at: Clock.now()}

      case Repo.insert_all(BudgetShare, [row], on_conflict: :nothing) do
        {1, _} -> Updates.changed(user.id) && {:ok, member}
        {0, _} -> {:error, :already}
      end
    end
  end

  @doc "The User stops sharing their Budget with that one, at once."
  @spec stop!(User.t(), String.t(), String.t()) :: :ok
  def stop!(user, id, member_id) do
    for %{id: ^member_id} <- members(user, id) do
      Repo.delete_all(
        from s in BudgetShare, where: s.budget_id == ^id and s.user_id == ^member_id
      )

      Sharing.tell([member_id])
    end

    :ok
  end

  defp member_ids(id),
    do: Repo.all(from s in BudgetShare, where: s.budget_id == ^id, select: s.user_id)

  # What others change

  @doc "When two Accounts become one, what covered the one covers the other."
  def move_account(from_id, to_id) do
    ids = Repo.all(from a in BudgetAccount, where: a.account_id == ^from_id, select: a.budget_id)
    Repo.insert_all(BudgetAccount, Enum.map(ids, &row(&1, to_id)), on_conflict: :nothing)
  end

  @doc """
  When a Category goes and `to` gets what it had, so does the limit that counts for `to`,
  in every Budget. No purchase may count for two, so where only what is in `to` has limits,
  they all become one for `to`.
  """
  def move_category(from_id, %Category{} = to) do
    budgets = from l in BudgetLimit, where: l.category_id == ^from_id, select: l.budget_id

    rows =
      from(l in BudgetLimit, where: l.budget_id in subquery(budgets), preload: :category)
      |> Repo.all()
      |> Enum.group_by(& &1.budget_id)

    for {budget_id, rows} <- rows do
      by_category = Enum.group_by(rows, & &1.category_id)
      target = Enum.find([to.id, to.parent_id], to.id, &(&1 && is_map_key(by_category, &1)))

      joined =
        for {id, [%{category: category} | _] = rows} <- by_category,
            id in [from_id, target] or category.parent_id == target,
            do: {id, rows}

      ids = Enum.map(joined, &elem(&1, 0))

      Repo.delete_all(
        from l in BudgetLimit, where: l.budget_id == ^budget_id and l.category_id in ^ids
      )

      days = for {_, rows} <- joined, row <- rows, uniq: true, do: row.since

      Repo.insert_all(
        BudgetLimit,
        for day <- days do
          amount =
            Money.every_digit(fn ->
              for {_, rows} <- joined, reduce: Decimal.new(0) do
                sum -> Decimal.add(sum, BudgetPlan.amount_on(rows, day) || 0)
              end
            end)

          %{budget_id: budget_id, category_id: target, since: day, amount: amount}
        end
      )
    end

    :ok
  end
end
