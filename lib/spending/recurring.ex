defmodule Spending.Recurring do
  @moduledoc """
  Recurring Transactions: bills, subscriptions and paychecks. They are found again each
  time from the Transactions a User can see (`Spending.RecurringPlan`), and stored
  nowhere. So one in a Shared Account comes only from what its viewer sees there, and a
  Hidden Transaction is to them as if it had never come.

  Nothing is expected in an Account of a Deleted User, as nothing comes there any more.

  What moved between a User's own Accounts is none, nor is a refund. What the owner of
  an Account says about one (`Spending.RecurringChoice`) counts for all who see it.
  """
  import Ecto.Query
  import Spending.Find, only: [called: 2, merchant: 1]

  alias Spending.{
    Access,
    Account,
    Accounts,
    Clock,
    Money,
    Month,
    RecurringChoice,
    RecurringPlan,
    Repo,
    TimeZone,
    Transaction,
    Updates,
    User
  }

  # Enough for one that comes every year
  @days 1200
  @links "recurring_choice_transactions"

  @doc "All that the User can see, whichever Account they are in, without the dismissed ones."
  @spec list(User.t()) :: [RecurringPlan.t()]
  def list(user), do: user |> all() |> Enum.reject(& &1.dismissed)

  @doc "`list/1` and the dismissed ones, each with its `account` and newest `transaction`."
  @spec all(User.t()) :: [RecurringPlan.t()]
  def all(user) do
    accounts = Map.new(Accounts.list(user), &{&1.id, &1})
    today = TimeZone.today(user)
    known = Map.new(accounts, fn {id, account} -> {id, known(account, user, today)} end)
    decimals = Map.new(accounts, fn {id, a} -> {id, Money.decimals(a.currency)} end)
    # A sync may have brought in another Account since they were read.
    rows = for row <- rows(user, today), is_map_key(accounts, row.account_id), do: row
    plans = RecurringPlan.plan(rows, choices(user), today, known, decimals)

    newest = by_id(user, Enum.map(plans, &hd(&1.rows).id))

    for plan <- plans,
        transaction = newest[hd(plan.rows).id],
        do: %{plan | account: accounts[plan.account_id], transaction: transaction}
  end

  @doc "The ids of the Transactions that those were found from."
  @spec ids([RecurringPlan.t()]) :: [String.t()]
  def ids(plans), do: for(plan <- plans, row <- plan.rows, do: row.id)

  # A sync may have taken one away since it was read.
  defp by_id(user, ids) do
    from([transaction: t] in Access.transactions(user), where: t.id in ^ids)
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end

  # Until when a bank has said what came
  defp known(%Account{source_id: "" <> _, complete_until: %DateTime{} = until}, user, _),
    do: until |> TimeZone.local(user) |> DateTime.to_date()

  defp known(_, _, today), do: today

  defp rows(user, today) do
    moved = from x in Access.transfers(user), select: x.transaction_id
    paid_back = from r in Access.refunds(user), select: r.refund_id

    user
    |> Access.transactions()
    |> exclude(:preload)
    |> where([transaction: t], t.date >= ^Date.add(today, -@days) and t.amount != 0)
    |> where([account: a], not is_nil(a.user_id))
    |> where([transaction: t], t.id not in subquery(moved) and t.id not in subquery(paid_back))
    |> select([transaction: t, edit: e], %{
      id: t.id,
      account_id: t.account_id,
      date: t.date,
      amount: t.amount,
      name: called(t, e),
      bank_name: merchant(t)
    })
    |> Repo.all()
  end

  defp choices(user) do
    choices = Repo.all(Access.recurring_choices(user))

    ids =
      from(x in @links,
        where: x.choice_id in ^Enum.map(choices, &Ecto.UUID.dump!(&1.id)),
        select: {type(x.choice_id, :binary_id), type(x.transaction_id, :binary_id)}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for choice <- choices, do: %{choice | transaction_ids: ids[choice.id] || []}
  end

  @doc """
  The one that a Transaction belongs to, also if it is dismissed. Raises
  `Spending.Access.NotFound` if it belongs to none, and `Forbidden` to `:change`
  somebody else's.
  """
  @spec get!(User.t(), String.t(), Access.purpose()) :: RecurringPlan.t()
  def get!(user, transaction_id, purpose) do
    %{id: id} = Access.transaction!(user, transaction_id, purpose)

    user |> all() |> Enum.find(fn plan -> Enum.any?(plan.rows, &(&1.id == id)) end) ||
      raise Access.NotFound
  end

  @doc """
  What is still expected up to the last day of the User's month, by currency, in the
  Accounts they count as their own. Both are above zero. One that is a little late is in
  it, and one that is `missed` isn't. `plans` is what `list/1` gives.
  """
  @spec still_expected(User.t(), [RecurringPlan.t()]) :: %{
          String.t() => %{bills: Decimal.t(), paychecks: Decimal.t()}
        }
  def still_expected(user, plans) do
    month = Month.of(user, TimeZone.today(user))

    for plan <- plans,
        plan.account.counted,
        _day <- RecurringPlan.days(plan, plan.next, month.last),
        reduce: %{} do
      sums ->
        none = %{bills: Decimal.new(0), paychecks: Decimal.new(0)}
        way = if RecurringPlan.paycheck?(plan), do: :paychecks, else: :bills

        sums
        |> Map.put_new(plan.account.currency, none)
        |> update_in([plan.account.currency, way], &Decimal.add(&1, Decimal.abs(plan.amount)))
    end
  end

  @doc "The Transactions it was found from, from the newest on, as pages show them."
  @spec transactions(User.t(), RecurringPlan.t()) :: [Transaction.t()]
  def transactions(user, plan) do
    ids = Enum.map(plan.rows, & &1.id)
    found = by_id(user, ids)
    for id <- ids, transaction = found[id], do: transaction
  end

  # What its User says about one

  def change(user, plan, params \\ %{}),
    do:
      RecurringChoice.changeset(shown(plan), params, plan.account.currency, TimeZone.today(user))

  # As it is now, whether found or said
  defp shown(plan) do
    amount = Decimal.abs(plan.amount)

    %RecurringChoice{
      name: plan.name,
      cadence: plan.cadence,
      amount: amount,
      amount_text: Money.plain(amount, plan.account.currency),
      date: plan.next
    }
  end

  @doc "The User corrects it. Only what they changed is theirs from now on; the rest goes on being found."
  @spec correct(User.t(), RecurringPlan.t(), map) ::
          {:ok, RecurringPlan.t()} | {:error, Ecto.Changeset.t()}
  def correct(user, plan, params) do
    plan = again!(user, plan)
    changeset = change(user, plan, params)

    with {:ok, said} <- Ecto.Changeset.apply_action(changeset, :update) do
      changed = Map.take(changeset.changes, [:name, :cadence, :amount, :date])

      # The same amount may be written in another way.
      changed =
        if changed[:amount] && Decimal.equal?(changed.amount, changeset.data.amount),
          do: Map.delete(changed, :amount),
          else: changed

      # It comes on other days from now on, so a day said before is of no use.
      changed =
        if changed[:cadence], do: Map.put(changed, :date, said.date), else: changed

      # How often it comes is kept too, for when it can no longer be found.
      if changed != %{}, do: say(plan, Map.put(changed, :cadence, said.cadence))
      Updates.changed(user.id)
      {:ok, again!(user, plan)}
    end
  end

  @doc "The User says that it isn't one, or that it is after all."
  @spec dismiss(User.t(), RecurringPlan.t(), boolean) :: :ok
  def dismiss(user, plan, dismissed \\ true) do
    plan = again!(user, plan)

    cond do
      plan.dismissed == dismissed -> :ok
      dismissed or plan.corrected -> say(plan, %{dismissed: dismissed})
      true -> Repo.delete!(plan.choice, allow_stale: true)
    end

    Updates.changed(user.id)
  end

  @doc "Forgets what the User said about it, so that it is as it was found."
  @spec forget(User.t(), RecurringPlan.t()) :: :ok
  def forget(user, plan) do
    choice = again!(user, plan).choice
    if choice, do: Repo.delete!(choice, allow_stale: true)
    Updates.changed(user.id)
  end

  defp again!(user, plan), do: get!(user, hd(plan.rows).id, :change)

  defp say(plan, fields) do
    choice = plan.choice || %RecurringChoice{account_id: plan.account_id}
    fields = Map.put(fields, :chosen_at, Clock.now())

    {:ok, _} =
      Repo.transact(fn ->
        choice = choice |> Ecto.Changeset.change(fields) |> Repo.insert_or_update!()
        link(choice.id, Enum.map(plan.rows, & &1.id))
        {:ok, choice}
      end)
  end

  defp link(choice_id, ids) do
    # One may be gone since the page was loaded.
    rows =
      from t in Transaction,
        where: t.id in ^ids,
        select: %{choice_id: type(^choice_id, :binary_id), transaction_id: t.id}

    Repo.insert_all(@links, rows, on_conflict: :nothing)
  end

  @doc "For `Spending.Duplicates.merge/2`: what was said about the one is about the other."
  def move(from_id, to_id) do
    rows =
      from x in @links,
        where: x.transaction_id == type(^from_id, :binary_id),
        select: %{choice_id: x.choice_id, transaction_id: type(^to_id, :binary_id)}

    Repo.insert_all(@links, rows, on_conflict: :nothing)
  end

  @doc "When two Accounts become one."
  def move_account(from_id, to_id) do
    Repo.update_all(from(c in RecurringChoice, where: c.account_id == ^from_id),
      set: [account_id: to_id]
    )
  end
end
