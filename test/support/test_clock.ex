defmodule Spending.TestClock do
  @moduledoc """
  A clock that only moves when a test says so. The stand-in Hub and Spending
  share one, as they share real time.
  """

  defstruct [:ref]

  def new(start \\ ~U[2026-06-15 09:00:00.000000Z]) do
    clock = %__MODULE__{ref: :atomics.new(1, [])}
    set(clock, start)
    clock
  end

  def now(clock), do: clock.ref |> :atomics.get(1) |> DateTime.from_unix!(:microsecond)

  def set(clock, time), do: :atomics.put(clock.ref, 1, DateTime.to_unix(time, :microsecond))

  @doc "Moves the clock on: `advance(clock, minute: 15)`. Units as in `DateTime.shift/2`."
  def advance(clock, duration), do: set(clock, DateTime.shift(now(clock), duration))
end
