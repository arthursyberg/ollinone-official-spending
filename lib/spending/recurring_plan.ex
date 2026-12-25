defmodule Spending.RecurringPlan do
  @moduledoc """
  One Recurring Transaction, and the pure function that works them all out from
  Transactions and what Users said about them: `Spending.Recurring` loads both.

    * `rows` - the Transactions it was found from, from the newest on. It has no id of
      its own: any of theirs leads to it.
    * `amount` - what is expected next: above zero for a paycheck, below for a bill
    * `next` - when it is expected next, which is a few days ago if it is a little late
    * `missed` - the day on which it should have come but didn't, or nil
    * `rise` - the last time a bill went up, and stayed there: `from`, `to` and the day
      `on`. Both amounts are above zero.
    * `new` - it began not long ago, in an Account that was there before
    * `dismissed` - its User said that it isn't one
    * `corrected` - its User said something else about it

  It ends by itself once it didn't come twice.
  """
  alias Spending.{Cadence, RecurringChoice, RecurringFinder}

  @enforce_keys [:account_id, :rows, :cadence]
  defstruct [
    :account_id,
    :rows,
    :cadence,
    :anchor,
    :name,
    :amount,
    :yearly,
    :next,
    :missed,
    :rise,
    :choice,
    # `Spending.Recurring` adds these: the Account, and the newest Transaction as pages show it
    :account,
    :transaction,
    new: false,
    dismissed: false,
    corrected: false
  ]

  @type row :: %{
          id: String.t(),
          account_id: String.t(),
          date: Date.t(),
          amount: Decimal.t(),
          name: String.t(),
          bank_name: String.t()
        }
  @type t :: %__MODULE__{
          account_id: String.t(),
          rows: [row],
          cadence: Cadence.t(),
          name: String.t(),
          amount: Decimal.t(),
          yearly: Decimal.t(),
          next: Date.t(),
          missed: Date.t() | nil,
          rise: %{from: Decimal.t(), to: Decimal.t(), on: Date.t()} | nil,
          new: boolean,
          dismissed: boolean,
          corrected: boolean
        }

  # How long one is waited for before it has ended, at most
  @longest_wait 60

  @doc """
  All that repeats now, with those that are dismissed. `known` is until when it is known
  what came to each Account, and `decimals` how many decimals its currency has.
  """
  @spec plan([row], [%RecurringChoice{}], Date.t(), %{String.t() => Date.t()}, %{
          String.t() => non_neg_integer
        }) :: [t]
  def plan(rows, choices, today, known, decimals) do
    began =
      Map.new(Enum.group_by(rows, & &1.account_id, & &1.date), fn {id, dates} ->
        {id, Enum.min(dates, Date)}
      end)

    work_out = fn plan, choice ->
      # What isn't known for long is taken to have ended.
      known = Enum.max([known[plan.account_id], Date.add(today, -@longest_wait)], Date)

      plan
      |> expect(decimals[plan.account_id])
      |> choose(choice)
      |> schedule(today, known)
      |> put_new(began[plan.account_id], today)
    end

    groups = groups(rows)

    found =
      for group <- groups, run <- RecurringFinder.runs(group) do
        %__MODULE__{account_id: hd(group).account_id, rows: run.rows, cadence: run.cadence}
      end

    pairs = by_transactions(found, choices)
    used = for plan <- found, row <- plan.rows, into: MapSet.new(), do: row.id

    live =
      for plan <- found,
          choice <- [pairs[plan]],
          plan = plan |> with_newer(choice, groups, used) |> work_out.(choice),
          do: plan

    # What was said also counts for one that has none of those Transactions, as after it
    # stopped for a while, or that doesn't come regularly enough to be found.
    left = choices -- Enum.map(live, & &1.choice)

    Enum.reduce(left, live, fn choice, live ->
      alike = Enum.filter(live, &(&1.choice == nil and alike?(&1, choice, groups)))

      cond do
        alike != [] ->
          newest = Enum.max_by(alike, &Date.to_gregorian_days(hd(&1.rows).date))

          again = %__MODULE__{
            account_id: newest.account_id,
            rows: newest.rows,
            cadence: newest.cadence
          }

          List.delete(live, newest) ++ List.wrap(work_out.(again, choice))

        choice.dismissed ->
          live

        true ->
          live ++
            (choice |> held(groups, live) |> Enum.flat_map(&List.wrap(work_out.(&1, choice))))
      end
    end)
  end

  # Those of one name in one Account that go one way. The bank's name and the one a User
  # gave are both good, so that renaming one doesn't take it from the others.
  defp groups(rows) do
    rows
    |> Enum.group_by(&{&1.account_id, Decimal.positive?(&1.amount)})
    |> Map.values()
    |> Enum.flat_map(fn rows ->
      names = Enum.reduce(rows, %{}, &join(&2, {:bank, &1.bank_name}, {:shown, key(&1.name)}))
      rows |> Enum.group_by(&root(names, {:bank, &1.bank_name})) |> Map.values()
    end)
  end

  defp key(name), do: String.downcase(name)

  defp join(names, a, b) do
    case {root(names, a), root(names, b)} do
      {same, same} -> names
      {a, b} -> Map.put(names, a, b)
    end
  end

  defp root(names, name) do
    case names do
      %{^name => next} -> root(names, next)
      _ -> name
    end
  end

  # What was said about each, by the Transactions they share. A dismissed one stays so
  # even if it is now found as two; what else was said is for the newest of them.
  defp by_transactions(found, choices) do
    for choice <- Enum.sort_by(choices, &DateTime.to_unix(&1.chosen_at, :microsecond)),
        ids = MapSet.new(choice.transaction_ids),
        shared = Enum.filter(found, fn plan -> Enum.any?(plan.rows, &(&1.id in ids)) end),
        shared != [],
        plan <-
          if(choice.dismissed,
            do: shared,
            else: [Enum.max_by(shared, &Date.to_gregorian_days(hd(&1.rows).date))]
          ),
        into: %{},
        do: {plan, choice}
  end

  defp alike?(plan, choice, groups) do
    group = Enum.find(groups, fn group -> Enum.any?(group, &(&1.id == hd(plan.rows).id)) end)
    near = said_near(group, choice)
    Enum.any?(near, &RecurringFinder.near?(&1.amount, hd(plan.rows).amount))
  end

  # Of these, those that it was said about
  defp said_near(group, choice) do
    ids = MapSet.new(choice.transaction_ids)
    Enum.filter(group, &(&1.id in ids))
  end

  # One that its User corrected, though it isn't found
  defp held(choice, groups, live) do
    used = for plan <- live, row <- plan.rows, into: MapSet.new(), do: row.id

    for group <- groups, said = said_near(group, choice), said != [] do
      %__MODULE__{
        account_id: choice.account_id,
        rows: RecurringFinder.newest_first(said),
        cadence: choice.cadence
      }
      |> with_newer(choice, groups, used)
    end
    |> Enum.take(1)
  end

  # What came later on the days that its User said, though it isn't found with the others
  defp with_newer(plan, %{dismissed: false} = choice, groups, used) do
    newest = hd(plan.rows)
    group = Enum.find(groups, fn group -> Enum.any?(group, &(&1.id == newest.id)) end)
    first = choice.date || newest.date

    newer =
      Enum.filter(group, fn row ->
        Date.after?(row.date, newest.date) and row.id not in used and
          RecurringFinder.near?(row.amount, newest.amount) and
          Cadence.off_from(choice.cadence, first, row.date) <= Cadence.late(choice.cadence)
      end)

    %{plan | rows: RecurringFinder.newest_first(newer) ++ plan.rows}
  end

  defp with_newer(plan, _, _, _), do: plan

  defp expect(plan, decimals) do
    amounts = Enum.map(plan.rows, & &1.amount)
    rise = rise(plan)

    # The last one, if they are the same for a while. Else what the last few come to.
    amount =
      case amounts do
        [a, b, c | _] ->
          if rise != nil or Decimal.equal?(a, b) or Decimal.equal?(b, c),
            do: a,
            else: [a, b, c] |> average() |> Decimal.round(decimals)

        [a | _] ->
          a
      end

    %{plan | name: hd(plan.rows).name, amount: amount, rise: rise}
  end

  defp average([first | rest]) do
    rest |> Enum.reduce(first, &Decimal.add/2) |> Decimal.div(1 + length(rest))
  end

  defp rise(%{rows: [newest | older], cadence: cadence}) do
    {_, before} = Enum.split_while(older, &Decimal.equal?(&1.amount, newest.amount))

    steady =
      case before do
        [a, b | _] -> cadence == :yearly or Decimal.equal?(a.amount, b.amount)
        [_] -> cadence == :yearly
        [] -> false
      end

    if steady and Decimal.negative?(newest.amount) and
         Decimal.lt?(newest.amount, hd(before).amount) do
      first = Enum.at([newest | older], length(older) - length(before))
      %{from: Decimal.abs(hd(before).amount), to: Decimal.abs(newest.amount), on: first.date}
    end
  end

  defp choose(plan, nil), do: plan

  defp choose(plan, choice) do
    amount =
      case choice.amount do
        nil -> plan.amount
        amount -> if Decimal.negative?(plan.amount), do: Decimal.negate(amount), else: amount
      end

    %{
      plan
      | choice: choice,
        dismissed: choice.dismissed,
        corrected: RecurringChoice.corrects?(choice),
        name: choice.name || plan.name,
        cadence: choice.cadence || plan.cadence,
        amount: amount
    }
  end

  # When it comes next, or nil if it has ended
  defp schedule(%{cadence: cadence, choice: choice} = plan, today, known) do
    last = hd(plan.rows)
    after_last = Date.add(last.date, div(Cadence.days(cadence), 2) + 1)

    {anchor, due} =
      case choice do
        # What was said counts from that day on.
        %{date: %Date{} = date} ->
          if last.id in choice.transaction_ids or Date.before?(after_last, date),
            do: {date, date},
            else: {date, first(cadence, date, after_last)}

        _ ->
          anchor = anchor(plan)
          {anchor, first(cadence, anchor, after_last)}
      end

    late = Cadence.late(cadence)
    second = first(cadence, anchor, Date.add(due, 1))
    ended = Enum.min([second, Date.add(due, @longest_wait)], Date)

    unless Date.after?(known, Date.add(ended, late)) do
      missed = Date.after?(known, Date.add(due, late))
      # Until it is known whether it came, there is no saying that it didn't.
      over = missed or Date.after?(today, Date.add(due, late))
      next = if over, do: first(cadence, anchor, Enum.max([second, today], Date)), else: due

      %{
        plan
        | anchor: anchor,
          next: next,
          missed: if(missed, do: due),
          yearly: Decimal.mult(plan.amount, Cadence.year(cadence))
      }
    end
  end

  defp first(cadence, anchor, date),
    do: Cadence.nth(cadence, anchor, Cadence.from(cadence, anchor, date))

  # The day that the others are nearest to, as one may be early or late for a weekend
  defp anchor(%{rows: rows, cadence: cadence}) do
    dates = rows |> Enum.take(6) |> Enum.map(& &1.date)

    Enum.min_by(dates, fn anchor ->
      dates |> Enum.map(&Cadence.off_from(cadence, anchor, &1)) |> Enum.sum()
    end)
  end

  defp put_new(nil, _, _), do: nil

  defp put_new(plan, began, today) do
    first = List.last(plan.rows).date
    days = Cadence.days(plan.cadence)

    new =
      Date.diff(first, began) > days + Cadence.late(plan.cadence) and
        Date.diff(today, first) <= days * Cadence.least(plan.cadence)

    %{plan | new: new}
  end

  @doc "The days on which it is expected in a period, from `next` on."
  @spec days(t, Date.t(), Date.t()) :: [Date.t()]
  def days(plan, from, to) do
    from = Enum.max([from, plan.next], Date)

    Cadence.from(plan.cadence, plan.anchor, from)
    |> Stream.iterate(&(&1 + 1))
    |> Stream.map(&Cadence.nth(plan.cadence, plan.anchor, &1))
    |> Enum.take_while(&(not Date.after?(&1, to)))
  end

  @doc "The next `n` days on which any of them is expected, in order."
  @spec coming([t], pos_integer) :: [{Date.t(), t}]
  def coming(plans, n) do
    plans
    |> Enum.flat_map(fn plan ->
      start = Cadence.from(plan.cadence, plan.anchor, plan.next)
      for i <- 0..(n - 1), do: {Cadence.nth(plan.cadence, plan.anchor, start + i), plan}
    end)
    |> Enum.sort_by(fn {day, plan} -> {Date.to_gregorian_days(day), plan.name} end)
    |> Enum.take(n)
  end

  @doc "Whether it brings money in."
  def paycheck?(plan), do: Decimal.positive?(plan.amount)
end
