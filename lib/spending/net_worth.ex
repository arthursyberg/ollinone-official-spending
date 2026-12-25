defmodule Spending.NetWorth do
  @moduledoc """
  Everything a User owns minus everything they owe, now and over time, one for each
  currency. It counts their own Accounts, those shared with them that they count in
  their totals, and their Possessions.

  An Account from a bank counts from its first sync, by what its bank reported
  (`Spending.Balance`). A Manual one counts from the day it was added, or its first
  Transaction, by its Transactions. A Possession counts from its first value. Each
  amount holds until the next one.

  An Account that is shared with them counts from the day it was. Its past is its
  balance now without the Transactions they can see since, never what its bank
  reported or its own Transactions add up to: a step between those that no
  Transaction explains would give away one that is kept from them.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Account,
    Accounts,
    Balance,
    Possessions,
    Repo,
    Sharing,
    TimeZone,
    Transaction
  }

  defstruct [:currency, :now, :owned, :owed, :points]

  @type t :: %__MODULE__{
          currency: String.t(),
          now: Decimal.t(),
          owned: Decimal.t(),
          owed: Decimal.t(),
          points: [{Date.t(), Decimal.t()}]
        }

  @doc "Only what it is now, by currency. `accounts` are what `Spending.Accounts.list/1` gives."
  @spec now(Spending.User.t(), [Account.t()]) :: [{String.t(), Decimal.t()}]
  def now(user, accounts) do
    counted = for a <- accounts, a.counted, do: {a.currency, a.balance}
    possessions = for p <- Possessions.list(user), do: {p.currency, p.amount}

    (counted ++ possessions)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Enum.map(fn {currency, amounts} -> {currency, sum(amounts)} end)
    |> Enum.sort()
  end

  @doc "For each currency, from the first day there was anything in it until today."
  @spec list(Spending.User.t()) :: [t]
  def list(user) do
    today = TimeZone.today(user)

    {shared, own} =
      user |> Accounts.list() |> Enum.filter(& &1.counted) |> Enum.split_with(& &1.shared_by)

    {manual, fed} = Enum.split_with(own, &Account.manual?/1)
    possessions = Possessions.list(user)
    sums = sums(manual)
    began = began(user, fed)

    # Each with the day it begins, what it is now, and what it was on a day
    manual = for a <- manual, do: by_hand(a, sums[a.id] || [], user)
    possessions = for p <- possessions, do: possession(p)
    others = manual ++ shared(user, shared) ++ possessions

    first =
      Enum.min([today | Enum.map(others, & &1.from) ++ Map.values(began)], Date)

    days = days(first, today)
    reported = reported(fed, Enum.with_index(days), TimeZone.of(user))

    fed =
      for account <- fed do
        %{
          currency: account.currency,
          now: account.balance,
          past: for({_, n} <- Enum.with_index(days), do: reported[{account.id, n}])
        }
      end

    others =
      for item <- others do
        past = for day <- days, do: if(not Date.before?(day, item.from), do: item.on.(day))
        %{currency: item.currency, now: item.now, past: past}
      end

    add_up(fed ++ others, days)
  end

  # `past` has an amount for each of the days, or nil, and `now` stands for the last.
  defp add_up(items, days) do
    items
    |> Enum.group_by(& &1.currency)
    |> Enum.sort()
    |> Enum.map(fn {currency, items} ->
      now = Enum.map(items, & &1.now)

      points =
        items
        |> Enum.map(&List.replace_at(&1.past, -1, &1.now))
        |> Enum.zip_with(fn amounts -> Enum.reject(amounts, &is_nil/1) end)
        |> then(&Enum.zip(days, &1))
        |> Enum.drop_while(fn {_, amounts} -> amounts == [] end)
        |> Enum.map(fn {day, amounts} -> {day, sum(amounts)} end)

      %__MODULE__{
        currency: currency,
        now: sum(now),
        owned: now |> Enum.filter(&Decimal.positive?/1) |> sum(),
        owed: now |> Enum.filter(&Decimal.negative?/1) |> sum() |> Decimal.abs(),
        points: points
      }
    end)
  end

  # Every digit is kept, as SQL would.
  defp sum(amounts) do
    Decimal.Context.with(%Decimal.Context{precision: 100}, fn ->
      Enum.reduce(amounts, Decimal.new(0), &Decimal.add/2)
    end)
  end

  # Counted back from today, so that today is always one: every day for three months,
  # every week for two years, then every month.
  defp days(first, today) do
    earlier =
      case Date.diff(today, first) do
        days when days <= 92 -> &Date.add(today, -&1)
        days when days <= 731 -> &Date.add(today, -7 * &1)
        _ -> &Date.shift(today, month: -&1)
      end

    0
    |> Stream.iterate(&(&1 + 1))
    |> Stream.map(earlier)
    |> Enum.take_while(&(not Date.before?(&1, first)))
    |> Enum.reverse()
  end

  defp by_hand(account, sums, user) do
    added = account.inserted_at |> TimeZone.local(user) |> DateTime.to_date()

    %{
      currency: account.currency,
      now: account.balance,
      from: Enum.min([added | Enum.map(sums, &elem(&1, 0))], Date),
      on: fn day ->
        sum([
          account.starting_balance
          | for({date, amount} <- sums, not Date.after?(date, day), do: amount)
        ])
      end
    }
  end

  defp shared(_, []), do: []

  defp shared(user, accounts) do
    since = Sharing.since(user)

    seen =
      user
      |> Access.transactions()
      |> exclude(:preload)
      |> where([transaction: t], t.account_id in ^Enum.map(accounts, & &1.id))
      |> group_by([transaction: t], [t.account_id, t.date])
      |> select([transaction: t], {t.account_id, t.date, sum(t.amount)})
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), fn {_, date, amount} -> {date, amount} end)

    # One that has just been removed isn't there any more.
    for account <- accounts, at = since[account.id] do
      later = seen[account.id] || []

      %{
        currency: account.currency,
        now: account.balance,
        from: at |> TimeZone.local(user) |> DateTime.to_date(),
        on: fn day ->
          sum([
            account.balance
            | for({date, amount} <- later, Date.after?(date, day), do: Decimal.negate(amount))
          ])
        end
      }
    end
  end

  defp possession(possession) do
    %{
      currency: possession.currency,
      now: possession.amount,
      from: List.last(possession.values).date,
      on: fn day -> Enum.find(possession.values, &(not Date.after?(&1.date, day))).amount end
    }
  end

  # What the Transactions of each day come to, by Account. All of them count, as in
  # its balance.
  defp sums(accounts) do
    from(t in Transaction,
      where: t.account_id in ^Enum.map(accounts, & &1.id) and is_nil(t.dropped_at),
      group_by: [t.account_id, t.date],
      select: {t.account_id, t.date, sum(t.amount)}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), fn {_, date, amount} -> {date, amount} end)
  end

  defp began(user, accounts) do
    from(b in Balance,
      where: b.account_id in ^Enum.map(accounts, & &1.id),
      group_by: b.account_id,
      select: {b.account_id, min(b.at)}
    )
    |> Repo.all()
    |> Map.new(fn {id, at} -> {id, at |> TimeZone.local(user) |> DateTime.to_date()} end)
  end

  # What was last reported before each day ended, as what is owned or owed
  defp reported([], _, _), do: %{}

  defp reported(accounts, days, zone) do
    accounts = Map.new(accounts, &{&1.id, &1})
    ends = for {day, n} <- days, do: %{n: n, until: midnight(Date.add(day, 1), zone)}

    last =
      from b in Balance,
        where: b.account_id == parent_as(:account).id and b.at < parent_as(:day).until,
        order_by: [desc: b.at],
        limit: 1,
        select: %{reported: b.reported}

    from(a in Account,
      as: :account,
      join: d in values(ends, %{n: :integer, until: :utc_datetime_usec}),
      as: :day,
      on: true,
      inner_lateral_join: b in subquery(last),
      on: true,
      where: a.id in ^Map.keys(accounts),
      select: {{a.id, d.n}, b.reported}
    )
    |> Repo.all()
    |> Map.new(fn {{id, _} = key, reported} ->
      {key, Account.bank_balance(%{accounts[id] | reported_balance: reported})}
    end)
  end

  # Some zones skip midnight, or have it twice, when their clocks change.
  defp midnight(day, zone) do
    time =
      case DateTime.new(day, ~T[00:00:00.000000], zone) do
        {:ok, time} -> time
        {:ambiguous, first, _} -> first
        {:gap, _, later} -> later
      end

    DateTime.shift_zone!(time, "Etc/UTC")
  end
end
