defmodule Spending.EveryHour do
  @moduledoc """
  Runs a function at the start and then every hour, by Spending's own clock:
  `{Spending.EveryHour, {Module, :function}}`. While the database is away it is tried again.
  """
  use GenServer
  require Logger
  alias Spending.{Clock, Instance}

  @every_s 3600

  def child_spec(call), do: %{id: {__MODULE__, call}, start: {__MODULE__, :start_link, [call]}}
  def start_link(call), do: GenServer.start_link(__MODULE__, call)

  # `last` is when it last ran.
  @impl true
  def init(call), do: {:ok, {call, nil}, {:continue, :look}}

  @impl true
  def handle_continue(:look, state), do: look(state)

  @impl true
  def handle_info(:look, state), do: look(state)

  defp look({{module, function} = call, last}) do
    Process.send_after(self(), :look, Instance.current().config.sync_check_ms)
    now = Clock.now()

    if last == nil or DateTime.diff(now, last) >= @every_s do
      apply(module, function, [])
      {:noreply, {call, now}}
    else
      {:noreply, {call, last}}
    end
  rescue
    error ->
      Logger.warning("could not run #{inspect(module)}.#{function}: #{inspect(error.__struct__)}")
      {:noreply, {call, last}}
  end
end
