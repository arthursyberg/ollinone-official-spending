defmodule Spending.Cadence do
  @moduledoc "How often a Recurring Transaction comes, and on which days."

  @type t :: :weekly | :biweekly | :monthly | :two_monthly | :quarterly | :half_yearly | :yearly

  # `step` from one to the next, about how many `days` that is, and how many a `year`.
  # Each may be `off` that many days from when it should come. `least` is how many it
  # takes to say that something repeats.
  @cadences [
    weekly: %{step: [day: 7], days: 7, year: 52, off: 1, late: 2, least: 4},
    biweekly: %{step: [day: 14], days: 14, year: 26, off: 2, late: 3, least: 3},
    monthly: %{step: [month: 1], days: 30, year: 12, off: 4, late: 5, least: 3},
    two_monthly: %{step: [month: 2], days: 61, year: 6, off: 6, late: 6, least: 3},
    quarterly: %{step: [month: 3], days: 91, year: 4, off: 7, late: 7, least: 3},
    half_yearly: %{step: [month: 6], days: 182, year: 2, off: 8, late: 9, least: 3},
    yearly: %{step: [month: 12], days: 365, year: 1, off: 10, late: 10, least: 2}
  ]
  @names Keyword.keys(@cadences)

  def all, do: @names

  for {name, facts} <- @cadences, {fact, value} <- facts, fact != :step do
    def unquote(fact)(unquote(name)), do: unquote(value)
  end

  @doc "The day `n` times after the first, or before it. The 31st is the last day of a shorter month."
  @spec nth(t, Date.t(), integer) :: Date.t()
  for {name, %{step: [{unit, step}]}} <- @cadences do
    def nth(unquote(name), first, n), do: Date.shift(first, [{unquote(unit), unquote(step) * n}])
  end

  @doc "The first `n`, from 0 on, whose day is not before that date."
  @spec from(t, Date.t(), Date.t()) :: non_neg_integer
  def from(cadence, first, date) do
    # As many as there can be at least, so that a far day takes no long way
    n = max(div(Date.diff(date, first), days(cadence) + 1) - 1, 0)

    n
    |> Stream.iterate(&(&1 + 1))
    |> Enum.find(&(not Date.before?(nth(cadence, first, &1), date)))
  end

  @doc "How many days a date is from the nearest day that counts from `first`."
  def off_from(cadence, first, date) do
    n = round(Date.diff(date, first) / days(cadence))
    for(n <- (n - 1)..(n + 1), do: abs(Date.diff(date, nth(cadence, first, n)))) |> Enum.min()
  end
end
