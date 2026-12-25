defmodule Spending.ForecastPlan do
  @moduledoc """
  What one Account may come to on each day of the next 12 months, worked out by pure
  functions from what `Spending.Forecast` loads.

    * `days` - `{date, amount}` for today, which is what it has now, and each day after
    * `typical` - what else than Recurring Transactions comes to in 30 days, below zero
      if more goes out than comes in, or nil if there aren't as many days to tell by.
      It is the median of the last three times 30 days, so that one unusual purchase
      doesn't count as if it came every month. Transfers are in it, as they change what
      an Account has.
    * `plans` - the Recurring Transactions that are in it
    * `steps` - the days on which any of those is expected, in no order
    * `lowest` - the first day after today with the least, and how much that is
    * `below` - the first day on which it is below zero, which may be today. Always nil for
      a card, which is.
  """
  alias Spending.{Account, Money, RecurringPlan}

  @enforce_keys [:account, :today, :days]
  defstruct [:account, :today, :days, :typical, :lowest, :below, plans: [], steps: []]

  @type t :: %__MODULE__{
          account: Account.t(),
          today: Date.t(),
          days: [{Date.t(), Decimal.t()}],
          typical: Decimal.t() | nil,
          plans: [RecurringPlan.t()],
          steps: [Date.t()],
          lowest: {Date.t(), Decimal.t()},
          below: Date.t() | nil
        }

  @months 12
  # What is typical is from so many periods of so many days.
  @length 30
  @periods 3

  @doc "The periods up to today that tell what is typical, the newest first."
  @spec periods(Date.t()) :: [Date.Range.t()]
  def periods(today) do
    for n <- 0..(@periods - 1) do
      last = Date.add(today, -n * @length)
      Date.range(Date.add(last, 1 - @length), last)
    end
  end

  @doc "The last day of a forecast that is made today."
  def last(today), do: Date.shift(today, month: @months)

  @doc """
  `came` is what all Transactions came to in each of `periods/1`, and `began` the day of
  the first one there is.
  """
  @spec new(
          Account.t(),
          [RecurringPlan.t()],
          [{Date.Range.t(), Decimal.t()}],
          Date.t() | nil,
          Date.t()
        ) ::
          t
  def new(account, plans, came, began, today) do
    typical = typical(plans, came, began, account.currency)
    tomorrow = Date.add(today, 1)
    last = last(today)

    # One that is late may still come.
    recurring =
      for plan <- plans,
          day <- RecurringPlan.days(plan, plan.next, last),
          reduce: %{},
          do: (sums -> plus(sums, Enum.max([day, tomorrow], Date), plan.amount))

    {days, _} =
      for day <- Date.range(tomorrow, last),
          reduce: {[{today, account.balance}], account.balance} do
        {days, repeated} ->
          repeated = Decimal.add(repeated, recurring[day] || 0)
          besides = share(typical, Date.diff(day, today), account.currency)
          {[{day, Decimal.add(repeated, besides)} | days], repeated}
      end

    read(%__MODULE__{
      account: account,
      today: today,
      days: Enum.reverse(days),
      typical: typical,
      plans: plans,
      steps: Map.keys(recurring)
    })
  end

  @doc "The forecast with an amount that comes, or goes if it is below zero, on that day."
  @spec add(t, Date.t(), Decimal.t()) :: t
  def add(forecast, date, amount) do
    days =
      for {day, was} <- forecast.days,
          do: {day, if(Date.before?(day, date), do: was, else: Decimal.add(was, amount))}

    read(%{forecast | days: days})
  end

  @doc """
  Days that say enough for a chart of these forecasts of one Account: every week, and the
  day before and the day of all that comes or goes at once, so that no payday is missed.
  In between it only goes evenly up or down.
  """
  @spec days_to_show([t], [Date.t()]) :: [Date.t()]
  def days_to_show([%{today: today, days: days} | _] = forecasts, others \\ []) do
    weeks = for {{day, _}, n} <- Enum.with_index(days), rem(n, 7) == 0, do: day
    steps = Enum.flat_map(forecasts, & &1.steps) ++ others
    around = Enum.flat_map(steps, &[Date.add(&1, -1), &1])
    lowest = for forecast <- forecasts, do: elem(forecast.lowest, 0)
    below = for %{below: %Date{} = day} <- forecasts, do: day
    Enum.sort(Enum.uniq([last(today) | weeks ++ around ++ lowest ++ below]), Date)
  end

  @doc "What it may come to on these days."
  def on(forecast, days) do
    amounts = Map.new(forecast.days)
    for day <- days, do: {day, Map.fetch!(amounts, day)}
  end

  defp read(%{days: [_ | later] = days} = forecast) do
    # The first one of those with as little
    lowest =
      Enum.reduce(later, fn {_, a} = day, {_, least} = lowest ->
        if Decimal.lt?(a, least), do: day, else: lowest
      end)

    below = Enum.find(days, fn {_, amount} -> Decimal.negative?(amount) end)
    below = if below && not Account.owing?(forecast.account), do: elem(below, 0)
    %{forecast | lowest: lowest, below: below}
  end

  defp typical(plans, came, began, currency) do
    besides =
      for {period, net} <- came, began != nil and not Date.after?(began, period.first) do
        for plan <- plans, row <- plan.rows, row.date in period, reduce: net do
          net -> Decimal.sub(net, row.amount)
        end
      end

    if besides != [],
      do: besides |> Enum.sort(Decimal) |> median() |> Decimal.round(Money.decimals(currency))
  end

  defp median(sorted) do
    middle = div(length(sorted), 2)

    if rem(length(sorted), 2) == 1,
      do: Enum.at(sorted, middle),
      else:
        sorted |> Enum.at(middle) |> Decimal.add(Enum.at(sorted, middle - 1)) |> Decimal.div(2)
  end

  # What is typical, spread evenly
  defp share(nil, _, _), do: Decimal.new(0)

  defp share(typical, days, currency) do
    typical
    |> Decimal.mult(days)
    |> Decimal.div(@length)
    |> Decimal.round(Money.decimals(currency))
  end

  defp plus(sums, day, amount), do: Map.update(sums, day, amount, &Decimal.add(&1, amount))
end
