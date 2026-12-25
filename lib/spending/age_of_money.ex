defmodule Spending.AgeOfMoney do
  @moduledoc """
  How long money stays with a User before it is spent, by currency. The oldest money is
  spent first: each Debit takes from the Credits before it, in the order they came, and is
  as old as the days since. The age of money on a day is the average of what was spent in
  the 30 days up to it, each amount counting by its size.

  It is about the Accounts that money is spent from, `kinds/0`, among those the User
  counts, without those of a Deleted User, which no longer change. What moved between two of them neither came nor went; what moved to another
  one, such as a loan, went. What was in them before their first Transaction came on that
  day, as nobody knows when it really did, so what is spent of it is at least that old
  (`least`). What is spent before any money came is 0 days old, and the next money pays
  for it.

  What was there before is the balance now without the Transactions the User can see, as
  in `Spending.NetWorth`. Nothing is stored. `spend/3` is pure.
  """
  import Ecto.Query, only: [from: 2]
  alias Spending.{Access, Account, Accounts, Repo, Totals, User}

  @kinds [:checking, :savings, :card, :other]
  @days 30

  defstruct [:currency, :accounts, :since, :spent]

  @type spent :: %{date: Date.t(), amount: Decimal.t(), days: Decimal.t(), least: boolean}
  @type t :: %__MODULE__{
          currency: String.t(),
          accounts: [Account.t()],
          since: Date.t(),
          spent: [spent]
        }

  @doc "The kinds of Account that it is about."
  def kinds, do: @kinds

  @doc "How many days of spending an age is the average of."
  def days, do: @days

  @doc "For each currency with a Transaction in such an Account."
  @spec list(User.t()) :: [t]
  def list(user) do
    accounts =
      user
      |> Accounts.list()
      |> Enum.filter(&(&1.counted and Account.kind(&1) in @kinds and not Account.frozen?(&1)))
      |> Enum.group_by(& &1.currency)

    for {currency, accounts} <- Enum.sort(accounts),
        ids = Enum.map(accounts, & &1.id),
        [all] <- [Totals.list(user, %{accounts: ids})] do
      since = first_day(user, ids)
      before = accounts |> Enum.map(& &1.balance) |> sum() |> Decimal.sub(all.net)
      days = Totals.by(user, %{accounts: ids, moved: {:beyond, ids}}, :day)
      days = for {date, t} <- days, do: {date, t.in.all, t.out.all}

      %__MODULE__{
        currency: currency,
        accounts: accounts,
        since: since,
        spent: spend(before, since, days)
      }
    end
  end

  defp first_day(user, ids) do
    from([transaction: t] in Ecto.Query.exclude(Access.transactions(user), :preload),
      where: t.account_id in ^ids,
      select: min(t.date)
    )
    |> Repo.one()
  end

  @doc "The age of money on a day, or nil with less than 30 days before it or nothing spent in them."
  @spec on(t, Date.t()) :: %{days: non_neg_integer, least: boolean} | nil
  def on(%__MODULE__{} = age, date) do
    from = Date.add(date, 1 - @days)

    spent =
      for s <- age.spent, not Date.before?(s.date, from), not Date.after?(s.date, date), do: s

    if spent != [] and not Date.after?(age.since, from) do
      amount = spent |> Enum.map(& &1.amount) |> sum()

      days =
        spent |> Enum.map(& &1.days) |> sum() |> Decimal.div(amount) |> Decimal.round()

      %{days: Decimal.to_integer(days), least: Enum.any?(spent, & &1.least)}
    end
  end

  @doc """
  What was spent on each day, with its `amount` times how many `days` old each part of it
  was. `before` was there on the day `since`. `days` are `{date, in, out}` in any order.
  """
  @spec spend(Decimal.t(), Date.t(), [{Date.t(), Decimal.t(), Decimal.t()}]) :: [spent]
  def spend(before, since, days) do
    zero = Decimal.new(0)
    start = %{owed: Decimal.max(Decimal.negate(before), zero), had: :queue.new()}
    start = come(start, since, Decimal.max(before, zero), true)

    {spent, _} =
      days
      |> Enum.sort_by(&elem(&1, 0), Date)
      |> Enum.flat_map_reduce(start, fn {date, came, went}, money ->
        # What comes and goes on one day has no order.
        money = come(money, date, came, false)

        if Decimal.positive?(went) do
          {days, least, money} = go(money, date, went, zero, false)
          {[%{date: date, amount: went, days: days, least: least}], money}
        else
          {[], money}
        end
      end)

    spent
  end

  # What was spent before any came is paid for first.
  defp come(money, date, amount, least) do
    paid = Decimal.min(money.owed, amount)
    left = Decimal.sub(amount, paid)
    money = %{money | owed: Decimal.sub(money.owed, paid)}

    if Decimal.positive?(left),
      do: %{money | had: :queue.in({date, left, least}, money.had)},
      else: money
  end

  defp go(money, date, amount, days, least) do
    case :queue.out(money.had) do
      {:empty, _} ->
        {days, least, %{money | owed: Decimal.add(money.owed, amount)}}

      {{:value, {came, there, from_before}}, rest} ->
        taken = Decimal.min(there, amount)
        days = Decimal.add(days, Decimal.mult(taken, Date.diff(date, came)))
        least = least or from_before

        case Decimal.compare(there, amount) do
          :gt ->
            had = :queue.in_r({came, Decimal.sub(there, amount), from_before}, rest)
            {days, least, %{money | had: had}}

          :eq ->
            {days, least, %{money | had: rest}}

          :lt ->
            go(%{money | had: rest}, date, Decimal.sub(amount, there), days, least)
        end
    end
  end

  defp sum(amounts), do: Enum.reduce(amounts, Decimal.new(0), &Decimal.add/2)
end
