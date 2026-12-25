defmodule Spending.Sync.Schedule do
  @moduledoc """
  Starts the sync of every SimpleFIN Connection that is due, by Spending's own
  clock. What fell due while Spending was stopped is synced at the start.
  """
  use GenServer
  import Ecto.Query
  require Logger
  alias Spending.{Clock, Connection, Instance, Jobs, Repo, Sync}

  def start_link(_), do: GenServer.start_link(__MODULE__, nil)

  @impl true
  def init(_), do: {:ok, nil, {:continue, :look}}

  @impl true
  def handle_continue(:look, state), do: look(state)

  @impl true
  def handle_info(:look, state), do: look(state)

  defp look(state) do
    Process.send_after(self(), :look, Instance.current().config.sync_check_ms)

    from(c in Connection, where: c.next_sync_at <= ^Clock.now(), select: c.id)
    |> Repo.all()
    |> Enum.each(&Jobs.insert(Sync.new(%{connection_id: &1})))

    {:noreply, state}
  rescue
    # The database is away. It is looked for again.
    error ->
      Logger.warning("could not look for due syncs: #{inspect(error.__struct__)}")
      {:noreply, state}
  end
end
