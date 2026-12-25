defmodule Spending.Receipts.Schedule do
  @moduledoc """
  Deletes files that no receipt has at the start and then every hour, by Spending's own
  clock: what a stop or a failure left.
  """
  use GenServer
  require Logger
  alias Spending.{Clock, Instance, Receipts}

  @every_s 3600

  def start_link(_), do: GenServer.start_link(__MODULE__, nil)

  # The state is when it was last done.
  @impl true
  def init(_), do: {:ok, nil, {:continue, :look}}

  @impl true
  def handle_continue(:look, last), do: look(last)

  @impl true
  def handle_info(:look, last), do: look(last)

  defp look(last) do
    Process.send_after(self(), :look, Instance.current().config.sync_check_ms)
    now = Clock.now()

    if last == nil or DateTime.diff(now, last) >= @every_s do
      Receipts.clean_up()
      {:noreply, now}
    else
      {:noreply, last}
    end
  rescue
    # The database is away. It is tried again.
    error ->
      Logger.warning("could not look for unused files: #{inspect(error.__struct__)}")
      {:noreply, last}
  end
end
