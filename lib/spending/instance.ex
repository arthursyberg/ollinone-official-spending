defmodule Spending.Instance do
  @moduledoc """
  One running Spending: its config, clock and database, and the processes that
  work on them. The container runs exactly one. In tests every test starts its
  own, so they can all run at once.

  Code never passes an instance around. `current/0` finds it, and `Spending.Repo`
  and `Spending.Clock` use that. In tests it is found through the process that
  started or called this one (`$ancestors`, `$callers`), so start processes under
  this supervisor or with `Task`, not with a bare `spawn`.

  Anything that needs the database running, such as jobs, starts after
  `Spending.Migrator` says the instance is ready.
  """
  use Supervisor

  @key :spending_instance
  @many Application.compile_env(:spending, :many_instances, false)

  defstruct [:config, :repo, :now, :ready, :cache]

  @doc """
  Options: `:config` (`Spending.Config`, required), `:now` (a function returning
  the time) and `:repo` (the name to run the database pool under).
  """
  def start_link(opts) do
    instance = %__MODULE__{
      config: Keyword.fetch!(opts, :config),
      repo: Keyword.get(opts, :repo, Spending.Repo),
      now: Keyword.get(opts, :now, &DateTime.utc_now/0),
      ready: :atomics.new(1, []),
      # What was learned from the Hub since the start (`Spending.Hub`)
      cache: :ets.new(:spending_cache, [:public, read_concurrency: true])
    }

    Supervisor.start_link(__MODULE__, instance)
  end

  @impl true
  def init(instance) do
    put(instance)

    children = [
      {
        Spending.Repo,
        # Come back soon after the database does.
        # PostgreSQL would compile the bigger queries first, which takes it seconds, to
        # save some milliseconds.
        # And it plans each query for what is asked: one plan for any period and any
        # Accounts took a report minutes instead of half a second.
        name: instance.repo,
        url: instance.config.database_url,
        parameters: [jit: "off", plan_cache_mode: "force_custom_plan"],
        pool_size: if(@many, do: 3, else: 10),
        backoff_min: 200,
        backoff_max: 3_000
      },
      {Spending.Migrator, instance},
      {Spending.Updates, instance},
      {Spending.Jobs, {instance, self()}}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end

  if @many do
    def put(instance), do: Process.put(@key, instance)

    def current do
      Process.get(@key) ||
        case search(related(self()), MapSet.new([self()])) do
          nil ->
            raise "no Spending instance: call start_spending/1 first, and start processes " <>
                    "under Spending.Instance or with Task (see its moduledoc)"

          instance ->
            put(instance)
            instance
        end
    end

    defp search([], _seen), do: nil

    defp search([pid | rest], seen) do
      cond do
        MapSet.member?(seen, pid) -> search(rest, seen)
        instance = dictionary(pid, @key) -> instance
        true -> search(rest ++ related(pid), MapSet.put(seen, pid))
      end
    end

    defp related(pid) do
      for key <- [:"$callers", :"$ancestors"],
          process <- dictionary(pid, key) || [],
          found = if(is_atom(process), do: Process.whereis(process), else: process),
          do: found
    end

    defp dictionary(pid, key) do
      case Process.info(pid, {:dictionary, key}) do
        {_, :undefined} -> nil
        {_, value} -> value
        nil -> nil
      end
    end
  else
    def put(instance), do: :persistent_term.put(@key, instance)
    def current, do: :persistent_term.get(@key)
  end

  @doc "Says the database is migrated."
  def ready!(instance), do: :atomics.put(instance.ready, 1, 1)

  @doc "Waits up to `ms` for the database to be migrated. Returns whether it is."
  def await_ready(instance, ms) do
    cond do
      :atomics.get(instance.ready, 1) == 1 ->
        true

      ms <= 0 ->
        false

      true ->
        Process.sleep(min(ms, 20))
        await_ready(instance, ms - 20)
    end
  end
end
