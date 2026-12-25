defmodule Spending.Jobs do
  @moduledoc """
  Runs Oban for one `Spending.Instance`, once the database is migrated. Add jobs
  with `insert/1`, never with `Oban.insert/1`, and only after what they are about
  is committed.

  There is only ever one Spending on a database, so a job that a stop cut short
  is started again at the next start.
  """
  use Task, restart: :transient
  import Ecto.Query
  require Logger
  alias Spending.{Alerts, EveryHour, Instance, Receipts, Repo, Sync}

  @doc "Takes the instance and the supervisor to start Oban under."
  def start_link({instance, supervisor}),
    do: Task.start_link(__MODULE__, :run, [instance, supervisor])

  def run(instance, supervisor) do
    if Instance.await_ready(instance, 60_000),
      do: start(instance, supervisor, 100),
      else: run(instance, supervisor)
  end

  defp start(instance, supervisor, delay) do
    # It may be tried once more than the times it was given.
    Repo.update_all(from(j in Oban.Job, where: j.state == "executing"),
      set: [state: "available"],
      inc: [max_attempts: 1]
    )

    {:ok, _} = Supervisor.start_child(supervisor, {Oban, options(instance)})
    {:ok, _} = Supervisor.start_child(supervisor, Sync.Schedule)
    {:ok, _} = Supervisor.start_child(supervisor, {EveryHour, {Alerts, :check_everyone}})
    {:ok, _} = Supervisor.start_child(supervisor, {EveryHour, {Receipts, :clean_up}})
  rescue
    error ->
      Logger.warning(
        "jobs not started, trying again in #{delay} ms: #{inspect(error.__struct__)}"
      )

      Process.sleep(delay)
      start(instance, supervisor, min(delay * 2, 5_000))
  end

  defp options(instance) do
    [
      name: name(instance),
      repo: {Repo, dynamic_repo: fn -> instance.repo end},
      queues: [sync: 3, alerts: 1],
      plugins: [{Oban.Plugins.Pruner, max_age: 86_400}],
      # There is no other node to hear from or to agree with.
      notifier: Oban.Notifiers.Isolated,
      peer: Oban.Peers.Isolated,
      shutdown_grace_period: instance.config.jobs_shutdown_ms
    ]
  end

  @doc "Adds a job. Before Oban has started it does nothing: `Spending.Sync.Schedule` adds what is due."
  def insert(job) do
    name = name(Instance.current())
    if Oban.whereis(name), do: {:ok, _} = Oban.insert(name, job)
    :ok
  end

  @doc "For a job about what is gone: nothing says that there ever was one."
  def forget(job) do
    Repo.delete_all(from j in Oban.Job, where: j.id == ^job.id)
    :ok
  end

  defp name(instance), do: {Oban, instance.repo}
end
