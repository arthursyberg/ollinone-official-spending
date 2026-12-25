defmodule Spending.RecurringFinder do
  @moduledoc """
  Finds what repeats among Transactions of one Account that have one name and go one
  way. It is a pure function, which `Spending.RecurringPlan` uses.

  A run is a line of them, each about one week, month or the like after the one before.
  It counts only if there are few others in between, or a coffee every day would be a
  weekly bill. First all are looked at together, whatever their amounts, so that a bill
  may rise, or vary with the weather: what comes there on the day it should is that bill,
  whatever it came to. If nothing repeats, then those of exactly one amount, and then those of about
  one, as a shop may sell a subscription and other things.
  """
  alias Spending.Cadence

  @type row :: %{
          required(:id) => String.t(),
          required(:date) => Date.t(),
          required(:amount) => Decimal.t(),
          optional(atom) => term
        }
  @type run :: %{cadence: Cadence.t(), rows: [row]}

  # What part of the Transactions in its time a run must have
  @share 0.75
  @near Decimal.new("1.25")

  @doc "The runs, each with its Transactions from the newest on."
  @spec runs([row]) :: [run]
  def runs(rows) do
    rows = newest_first(rows)

    case take(rows, :all) do
      {[], _} ->
        {runs, rest} = rows |> by_amount() |> each(&take(&1, :strict))
        {more, _} = rest |> by_near_amount() |> each(&take(&1, :strict))
        runs ++ more

      {runs, _} ->
        runs
    end
  end

  def newest_first(rows), do: Enum.sort_by(rows, &{Date.to_gregorian_days(&1.date), &1.id}, :desc)

  @doc "Whether two amounts are about the same."
  def near?(a, b) do
    [less, more] = Enum.sort([Decimal.abs(a), Decimal.abs(b)], Decimal)
    not Decimal.gt?(more, Decimal.mult(less, @near))
  end

  defp each(groups, fun) do
    {runs, rest} = groups |> Enum.map(fun) |> Enum.unzip()
    {Enum.concat(runs), rest |> Enum.concat() |> newest_first()}
  end

  # The best runs, then those in what is left, with what is left in the end
  defp take(rows, allowed, found \\ []) do
    case best(rows, allowed) do
      nil ->
        {found, rows}

      runs ->
        ids = for run <- runs, row <- run.rows, into: MapSet.new(), do: row.id
        take(Enum.reject(rows, &(&1.id in ids)), :strict, found ++ runs)
    end
  end

  # Two purchases a year apart are chance, unless they cost the same.
  defp allowed?(:strict, :yearly, [%{amount: amount} | rows]),
    do: Enum.all?(rows, &Decimal.equal?(&1.amount, amount))

  defp allowed?(_, _, _), do: true

  defp best(rows, allowed) do
    one =
      for cadence <- Cadence.all(),
          # The newest may be something else.
          start <- 0..2,
          {newer, older} = Enum.split(rows, start),
          run = run(older, cadence),
          run != nil,
          covers?([run], rows),
          allowed?(allowed, cadence, run.rows),
          do: [if(allowed == :all, do: with_due(run, newer), else: run)]

    (one ++ twice_a_month(rows))
    |> Enum.max_by(&score/1, fn -> nil end)
  end

  # Those that came when it was due next, though not for about as much
  defp with_due(run, newer) do
    newer
    |> Enum.reverse()
    |> Enum.reduce(run, fn row, %{rows: [last | _]} = run ->
      due = Cadence.nth(run.cadence, last.date, 1)

      if abs(Date.diff(row.date, due)) <= Cadence.off(run.cadence),
        do: %{run | rows: [row | run.rows]},
        else: run
    end)
  end

  # Such as a paycheck on the 15th and the last
  defp twice_a_month(rows) do
    with %{} = first <- run(rows, :monthly),
         %{} = second <- run(rows -- first.rows, :monthly),
         true <- covers?([first, second], rows),
         do: [[first, second]],
         else: (_ -> [])
  end

  defp score(runs) do
    off = runs |> Enum.map(& &1.off) |> Enum.sum()
    count = runs |> Enum.map(&length(&1.rows)) |> Enum.sum()
    {count - (runs |> Enum.map(& &1.skips) |> Enum.sum()), -off / count}
  end

  defp covers?(runs, rows) do
    all = Enum.flat_map(runs, & &1.rows)
    since = all |> Enum.map(& &1.date) |> Enum.min(Date)
    length(all) >= @share * Enum.count(rows, &(not Date.before?(&1.date, since)))
  end

  defp run([], _), do: nil

  defp run([newest | older], cadence) do
    {rows, skips, off} = back(cadence, newest, older, [newest], 0, 0)
    count = length(rows)

    if count >= Cadence.least(cadence) and skips * 4 <= count and steady?(rows),
      do: %{cadence: cadence, rows: Enum.reverse(rows), skips: skips, off: off}
  end

  # Goes back from the newest as far as they come in time. One may be missing.
  defp back(cadence, newest, older, [last | _] = rows, skips, off) do
    with nil <- before(cadence, newest, older, last, 1),
         nil <- if(cadence != :yearly, do: before(cadence, newest, older, last, 2)) do
      {rows, skips, off}
    else
      {row, days, steps} ->
        older = Enum.drop_while(older, &(not Date.before?(&1.date, row.date)))
        back(cadence, newest, older, [row | rows], skips + steps - 1, off + days)
    end
  end

  defp before(cadence, newest, older, last, steps) do
    due = Cadence.nth(cadence, last.date, -steps)

    # They may drift, but not away.
    drift = Cadence.off(cadence) + if(cadence in [:weekly, :biweekly], do: 0, else: 1)

    older
    |> Enum.take_while(&(Date.diff(due, &1.date) <= Cadence.off(cadence)))
    |> Enum.filter(
      &(Date.diff(&1.date, due) <= Cadence.off(cadence) and
          Cadence.off_from(cadence, newest.date, &1.date) <= drift)
    )
    |> Enum.min_by(&{not near?(&1.amount, last.amount), abs(Date.diff(&1.date, due))}, fn ->
      nil
    end)
    |> then(&(&1 && {&1, abs(Date.diff(&1.date, due)), steps}))
  end

  # A bill may rise now and then, but mostly it is about what it was before.
  defp steady?(rows) do
    pairs = Enum.zip(rows, tl(rows))
    Enum.count(pairs, fn {a, b} -> near?(a.amount, b.amount) end) * 3 >= length(pairs) * 2
  end

  defp by_near_amount(rows) do
    rows
    |> Enum.sort_by(&Decimal.abs(&1.amount), Decimal)
    |> Enum.chunk_while(
      [],
      fn
        row, [last | _] = group ->
          if near?(row.amount, last.amount),
            do: {:cont, [row | group]},
            else: {:cont, newest_first(group), [row]}

        row, [] ->
          {:cont, [row]}
      end,
      &{:cont, newest_first(&1), []}
    )
  end

  defp by_amount(rows), do: rows |> Enum.group_by(&Decimal.normalize(&1.amount)) |> Map.values()
end
