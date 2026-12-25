defmodule Spending.Month do
  @moduledoc """
  A User's month, which starts on the day they chose, such as their payday. Where
  a month is too short to have that day, it starts on its last.
  """
  alias Spending.{Repo, User}

  @days 1..31

  @doc "The days to choose from."
  def days, do: @days

  @doc "The User's month that has that date in it."
  @spec of(User.t(), Date.t()) :: Date.Range.t()
  def of(%User{month_start: day}, date) do
    this = start(date, day)
    first = if Date.before?(date, this), do: start(Date.shift(date, month: -1), day), else: this
    Date.range(first, first |> Date.shift(month: 1) |> start(day) |> Date.add(-1))
  end

  def before(user, %Date.Range{first: first}), do: of(user, Date.add(first, -1))
  def next(user, %Date.Range{last: last}), do: of(user, Date.add(last, 1))

  @doc "The User's months that a period has days in, the first and last cut off where it ends."
  @spec all_of(User.t(), Date.Range.t()) :: [Date.Range.t()]
  def all_of(user, period) do
    month = of(user, period.first)

    if Date.before?(month.last, period.last) do
      rest = all_of(user, Date.range(Date.add(month.last, 1), period.last))
      [Date.range(period.first, month.last) | rest]
    else
      [period]
    end
  end

  # When the month that starts in the same calendar month as `date` does so
  defp start(date, day), do: %{date | day: min(day, Date.days_in_month(date))}

  @doc "Reads the day that a User chose."
  @spec read_day(term) :: {:ok, 1..31} | :error
  def read_day(text) when is_binary(text) do
    case Integer.parse(text) do
      {day, ""} when day in @days -> {:ok, day}
      _ -> :error
    end
  end

  def read_day(_), do: :error

  @doc "Their months start on that day from now on, past ones too."
  @spec change!(User.t(), 1..31) :: User.t()
  def change!(user, day) when day in @days,
    do: user |> Ecto.Changeset.change(month_start: day) |> Repo.update!()
end
