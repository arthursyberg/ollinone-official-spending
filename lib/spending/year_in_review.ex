defmodule Spending.YearInReview do
  @moduledoc """
  A year of the calendar as a `Spending.Report` for each currency, beside the year before.
  One that is still running is compared with the same days of the year before, and a
  currency that had nothing then with nothing.
  """
  import Ecto.Query, only: [from: 2]
  alias Spending.{Access, Report, Repo, TimeZone, Totals, User}

  defstruct [:year, :first, :running, :period, :before, :reports]

  defmodule Of do
    @moduledoc """
    The year in one currency. `since` is the day of its first Transaction ever, if that is
    within the days it is about, so that some of them may be missing. `month` is the row of
    the month with the most spent, and `more` and `less` those of the Categories with the
    most more and less spent than before. Each is nil if there is none.
    """
    defstruct [:report, :since, :month, :more, :less]
    @type t :: %__MODULE__{}
  end

  @type t :: %__MODULE__{
          year: integer,
          first: integer,
          running: boolean,
          period: Date.Range.t(),
          before: Date.Range.t(),
          reports: [Of.t()]
        }

  @doc "The review of a year up to this one, or without one, of the last with a Transaction."
  @spec get(User.t(), integer | nil) :: t
  def get(user, year \\ nil) do
    today = TimeZone.today(user)
    days = days(user)
    years = for {_, _, date} <- days, do: min(date.year, today.year)
    year = year || Enum.max(years, fn -> today.year end)
    last = Enum.min([today, Date.new!(year, 12, 31)], Date)
    period = Date.range(Date.new!(year, 1, 1), last)
    before = Date.range(Date.new!(year - 1, 1, 1), Date.shift(last, year: -1))
    first = Map.new(days, fn {currency, first, _} -> {currency, first} end)

    %__MODULE__{
      year: year,
      first: first |> Map.values() |> Enum.map(& &1.year) |> Enum.min(fn -> year end),
      running: last.month < 12 or last.day < 31,
      period: period,
      before: before,
      reports:
        for(
          report <- Report.list(user, %{period: period}, before),
          any?(report.total.now),
          do: report |> compared() |> of(first[report.currency])
        )
    }
  end

  # The first and last day with a Transaction, by currency
  defp days(user) do
    from([transaction: t, account: a] in Ecto.Query.exclude(Access.transactions(user), :preload),
      where: a.counted,
      group_by: a.currency,
      select: {a.currency, min(t.date), max(t.date)}
    )
    |> Repo.all()
  end

  defp compared(report),
    do: if(any?(report.total.before), do: report, else: Report.alone(report))

  defp any?(%Totals{} = t), do: Decimal.positive?(Decimal.add(t.in.all, t.out.all))

  # `first` is nil if a sync brought the first ones in since the days were read.
  defp of(report, first) do
    from = (report.before || report.period).first

    %Of{
      report: report,
      since: if(first && Date.after?(first, from), do: first),
      month: most(report.months, & &1.now.out.rest),
      more: report.before && most(spent(report), &Decimal.negate(Report.change(&1))),
      less: report.before && most(spent(report), &Report.change/1)
    }
  end

  defp spent(report), do: Enum.filter(report.categories, &(Report.way(&1) == :out))

  defp most(rows, amount) do
    row = Enum.max_by(rows, amount, Decimal, fn -> nil end)
    if row && Decimal.positive?(amount.(row)), do: row
  end
end
