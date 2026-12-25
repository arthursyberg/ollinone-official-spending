defmodule Spending.Migrator do
  @moduledoc """
  Runs the migrations at every start, in the background, and keeps trying while
  the database is unreachable: a container that exits fails its install.

  Ecto records what has run in `schema_migrations`, so running again changes
  nothing, and an empty database is never taken to mean a first start.
  """
  use Task, restart: :transient
  require Logger
  alias Spending.Instance

  def start_link(instance), do: Task.start_link(__MODULE__, :run, [instance])

  def run(instance, delay \\ 100) do
    migrate(instance.repo, instance.config.migrations_path)
    Logger.info("database migrated")
    Instance.ready!(instance)
  rescue
    error ->
      Logger.warning("migrations not run, trying again in #{delay} ms: #{message(error)}")
      Process.sleep(delay)
      run(instance, min(delay * 2, 5_000))
  end

  @doc "Applies every migration the database hasn't had yet. Only one process migrates at a time."
  def migrate(repo, path \\ nil) do
    path = path || Application.app_dir(:spending, "priv/repo/migrations")

    Ecto.Migrator.run(Spending.Repo, path, :up,
      all: true,
      dynamic_repo: repo,
      log: false,
      migration_lock: :pg_advisory_lock
    )
  end

  defp message(error), do: error |> Exception.message() |> String.split("\n") |> hd()
end
