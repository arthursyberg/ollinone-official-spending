defmodule Spending.Alerts.Schedule do
  @moduledoc """
  Looks for everybody's Alerts at the start and then every hour, by Spending's own clock,
  as a bill comes due or a month ends without anything coming in.
  """
  use GenServer
  import Ecto.Query
  require Logger
  alias Spending.{Alerts, Clock, Instance, Jobs, Repo, User}

  @every_s 3600

  def start_link(_), do: GenServer.start_link(__MODULE__, nil)

  # The state is when they were last looked for.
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
      for id <- Repo.all(from u in User, select: u.id),
          do: Jobs.insert(Alerts.Check.new(%{user_id: id}))

      {:noreply, now}
    else
      {:noreply, last}
    end
  rescue
    # The database is away. They are looked for again.
    error ->
      Logger.warning("could not look for Alerts: #{inspect(error.__struct__)}")
      {:noreply, last}
  end
end
