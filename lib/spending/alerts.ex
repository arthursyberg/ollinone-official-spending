defmodule Spending.Alerts do
  @moduledoc """
  What a User is told about their own money and connections (`Spending.Alert`).

  `check/1` finds every problem there is now from what the User can see now, and compares
  them with what is stored: a new one gets its Alert, one that is still there keeps it,
  also if it is dismissed, and that of one that is gone is deleted. So an Alert is there
  once however often this runs, and what comes back later is told again. Pages call it
  when they load, and `Spending.Alerts.Check` does so by itself, after a sync and every
  hour (`check_everyone/0`), and tells the open ones.

  As every problem comes from `Spending.Access`, nothing that is Hidden or Private to
  somebody else causes one. Only Accounts that the User counts as their own do, and a low
  balance only in one that is theirs: a Shared Account's has what is Hidden in it. A Budget
  that is shared with them causes one only if they can see every Account it covers, as it
  would tell of a purchase in the others when it is made.

  A new kind needs a place in `Spending.Alert`'s list, a `find/3` here, and its words in
  `SpendingWeb.Alerts`. It is on until its User turns it off. A `find/3` gives
  `{subject, transaction_ids, about}`: the first two say when it is still the same one.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Account,
    Accounts,
    Alert,
    AlertLimit,
    AlertSettings,
    Budgets,
    Connection,
    Connections,
    Forecast,
    Jobs,
    Recurring,
    RecurringPlan,
    Repo,
    TimeZone,
    User
  }

  # What only happened is told for this many days: a large Transaction, and a price rise.
  @large_days 7
  @rise_days 30

  @doc """
  What the User is told now, the most pressing first, without what they dismissed. `plans`
  are what `Spending.Recurring.list/1` gives, where that is known already.
  """
  @spec check(User.t(), [RecurringPlan.t()] | nil) :: [Alert.t()]
  def check(user, plans \\ nil) do
    {:ok, alerts} =
      Repo.transact(fn ->
        lock(user)
        # The page of a deleted User may still be loading.
        there = Repo.exists?(from u in User, where: u.id == ^user.id, lock: "FOR KEY SHARE")
        {:ok, if(there, do: keep(user, problems(user, plans || Recurring.list(user))), else: [])}
      end)

    Enum.reject(alerts, & &1.dismissed)
  end

  # One at a time for each User, so that no problem gets two
  defp lock(user),
    do:
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", ["alerts:" <> user.id])

  defp keep(user, problems) do
    # Of two that became one, the dismissed one counts.
    stored = user |> Access.alerts() |> order_by([a], desc: a.dismissed) |> Repo.all()

    {alerts, gone} =
      Enum.map_reduce(problems, stored, fn {kind, {subject, ids, about}}, stored ->
        found = Enum.find(stored, &same?(&1, kind, subject, ids))

        alert =
          (found || %Alert{user_id: user.id, kind: kind, subject: subject})
          |> Ecto.Changeset.change(transaction_ids: ids)
          |> Repo.insert_or_update!()

        {%{alert | about: about}, List.delete(stored, found)}
      end)

    Repo.delete_all(from a in Alert, where: a.id in ^Enum.map(gone, & &1.id))
    alerts
  end

  defp same?(alert, kind, subject, ids) do
    alert.kind == kind and alert.subject == subject and
      (ids == [] or Enum.any?(ids, &(&1 in alert.transaction_ids)))
  end

  defp problems(user, plans) do
    settings = settings(user)
    accounts = Accounts.list(user)
    plans = for plan <- plans, plan.account.counted, do: plan

    now = %{
      today: TimeZone.today(user),
      settings: settings,
      accounts: accounts,
      plans: plans,
      bills: Enum.reject(plans, &RecurringPlan.paycheck?/1)
    }

    for kind <- Alert.kinds(),
        kind not in settings.off,
        problem <- find(kind, user, now),
        do: {kind, problem}
  end

  # While a whole Connection is broken, what its banks said last is old.
  defp find(:connection, user, _) do
    Enum.flat_map(Connections.list(user), fn
      %Connection{problem: nil} = connection ->
        for {of, [error | _]} <- Enum.group_by(connection.errors, &about_which/1),
            do: {"#{connection.id}:#{of}", [], %{connection: connection, error: error}}

      connection ->
        [{connection.id, [], %{connection: connection, error: nil}}]
    end)
  end

  # The same one until it no longer is, whichever day it is expected on.
  defp find(:below, user, now) do
    for forecast <- user |> Forecast.list(now.accounts, now.plans) |> Forecast.short(),
        do: {forecast.account.id, [], %{forecast: forecast}}
  end

  defp find(:budget, user, %{settings: %{budget_percent: percent}} = now) do
    seen = Enum.map(now.accounts, & &1.id)

    for %{budget: budget} = plan <- Budgets.list(user),
        budget.shared_by == nil or Enum.all?(budget.accounts, &(&1.account_id in seen)),
        line <- plan.lines,
        Decimal.positive?(line.spent),
        not Decimal.lt?(Decimal.mult(line.spent, 100), Decimal.mult(line.limit, percent)) do
      {"#{budget.id}:#{line.category.id}:#{plan.month.first}", [], %{plan: plan, line: line}}
    end
  end

  defp find(:low, _user, now) do
    for account <- now.accounts,
        account.shared_by == nil and not account.closed and
          Account.kind(account) in [:checking, :savings],
        limit = AlertSettings.amount(now.settings, :low, account.currency),
        Decimal.lt?(account.balance, limit),
        do: {account.id, [], %{account: account, limit: limit}}
  end

  # What moved between their own Accounts, or comes again and again, is no surprise.
  defp find(:large, user, now) do
    limits =
      for account <- now.accounts,
          account.counted,
          limit = AlertSettings.amount(now.settings, :large, account.currency),
          do: {account.id, limit}

    large =
      Enum.reduce(limits, dynamic(false), fn {id, limit}, any ->
        dynamic(
          [transaction: t],
          ^any or (t.account_id == ^id and fragment("abs(?)", t.amount) >= ^limit)
        )
      end)

    moved = from x in Access.transfers(user), select: x.transaction_id
    repeated = for plan <- now.plans, row <- plan.rows, do: row.id

    transactions =
      user
      |> Access.transactions()
      |> where(^large)
      |> where([transaction: t], t.date > ^Date.add(now.today, -@large_days))
      |> where([transaction: t], t.id not in subquery(moved) and t.id not in ^repeated)
      |> order_by([transaction: t], desc: t.date, desc: t.id)
      |> Repo.all()

    for transaction <- transactions, do: {transaction.id, [], %{transaction: transaction}}
  end

  defp find(:due, _user, now) do
    last = Date.add(now.today, now.settings.bill_days)
    for bill <- now.bills, not Date.after?(bill.next, last), do: bill(bill, bill.next)
  end

  defp find(:missed, _user, now),
    do: for(bill <- now.bills, bill.missed, do: bill(bill, bill.missed))

  defp find(:rise, _user, now) do
    for %{rise: %{on: day}} = bill <- now.bills,
        Date.diff(now.today, day) < @rise_days,
        do: bill(bill, day)
  end

  defp find(:new, _user, now), do: for(bill <- now.bills, bill.new, do: bill(bill, "new"))

  defp bill(plan, subject), do: {"#{subject}", Enum.map(plan.rows, & &1.id), %{plan: plan}}

  defp about_which(error), do: error["account_id"] || error["connection_id"]

  @doc "Every hour, as a bill comes due or a month ends without anything coming in."
  def check_everyone do
    for id <- Repo.all(from u in User, select: u.id),
        do: Jobs.insert(__MODULE__.Check.new(%{user_id: id}))
  end

  @doc "The User has seen it, and isn't told again until the problem was gone. A broken connection stays."
  @spec dismiss(User.t(), String.t()) :: :ok
  def dismiss(user, id) do
    # One that is gone needs nothing.
    user
    |> Access.alerts()
    |> where([a], a.id == ^id and a.kind != :connection)
    |> Repo.update_all(set: [dismissed: true])

    :ok
  end

  @doc "When what the one id was about is about the other: a Transaction, or an Account."
  def move(from_id, to_id) do
    Repo.update_all(from(a in Alert, where: a.subject == ^from_id), set: [subject: to_id])

    from(a in Alert, where: ^from_id in a.transaction_ids)
    |> update([a],
      set: [
        transaction_ids:
          fragment(
            "array_replace(?, ?, ?)",
            a.transaction_ids,
            type(^from_id, :binary_id),
            type(^to_id, :binary_id)
          )
      ]
    )
    |> Repo.update_all([])
  end

  # What the User chooses

  @spec settings(User.t()) :: AlertSettings.t()
  def settings(user) do
    limits = Repo.all(from l in AlertLimit, where: l.user_id == ^user.id)
    settings = Repo.get(AlertSettings, user.id) || %AlertSettings{user_id: user.id}
    %{settings | limits: Map.new(limits, &{{&1.kind, &1.currency}, &1.amount})}
  end

  @doc "The currencies of the Accounts that the User counts as their own."
  def currencies(user),
    do: for(a <- Accounts.list(user), a.counted, uniq: true, do: a.currency) |> Enum.sort()

  def change(user, params \\ %{}) do
    currencies = currencies(user)

    user
    |> settings()
    |> AlertSettings.shown(currencies)
    |> AlertSettings.changeset(params, currencies)
  end

  @spec save(User.t(), map) :: {:ok, AlertSettings.t()} | {:error, Ecto.Changeset.t()}
  def save(user, params) do
    Repo.transact(fn ->
      with {:ok, settings} <-
             Repo.insert(change(user, params),
               on_conflict: :replace_all,
               conflict_target: :user_id
             ) do
        rows =
          for {{kind, currency}, amount} <- settings.limits,
              do: %{user_id: user.id, kind: kind, currency: currency, amount: amount}

        Repo.insert_all(AlertLimit, rows,
          on_conflict: {:replace, [:amount]},
          conflict_target: [:user_id, :kind, :currency]
        )

        {:ok, settings}
      end
    end)
  end

  @doc "This process gets `:alerts_checked` from here on, whenever they were looked for again."
  def subscribe(user), do: Phoenix.PubSub.subscribe(Spending.PubSub, topic(user.id))

  def tell(user), do: Phoenix.PubSub.broadcast(Spending.PubSub, topic(user.id), :alerts_checked)

  defp topic(user_id), do: "alerts:#{user_id}"
end
