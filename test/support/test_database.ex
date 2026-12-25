defmodule Spending.TestDatabase do
  @moduledoc """
  A database of its own for every test, on a real PostgreSQL 17 (the Hub's).

  The first `create!/1` starts a throwaway container, or uses the superuser URL
  in `TEST_DATABASE_URL`, and migrates a template once. Each test's database is a
  copy of it, made in about 20 ms and dropped after the test.

  The container removes itself as soon as this VM ends, however it ends.
  """
  use GenServer

  @image "postgres:17-alpine"
  # Stops when its input closes, which happens when the VM is gone.
  @script "docker-entrypoint.sh postgres -c fsync=off -c synchronous_commit=off " <>
            "-c full_page_writes=off -c max_connections=500 & cat; kill -INT $!; wait"

  def start_link, do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc """
  Creates a database and returns its URL; it is dropped when the test ends.
  `:migrated` has every migration, `:empty` has nothing in it.
  """
  def create!(kind \\ :migrated) do
    url = url!()
    create_named!(url, if(kind == :migrated, do: "TEMPLATE #{template()}", else: ""))
    url
  end

  @doc "A URL for a database that isn't there until `appear!/1`."
  def url! do
    url = database_url(name("test"))
    ExUnit.Callbacks.on_exit(fn -> sql!("DROP DATABASE IF EXISTS #{of(url)} WITH (FORCE)") end)
    url
  end

  def appear!(url), do: create_named!(url, "")

  @doc "Runs SQL on a test's database, for what no page can show."
  def query!(url, sql) do
    {:ok, connection} = Postgrex.start_link(connection_options(url))
    result = Postgrex.query!(connection, sql, [])
    GenServer.stop(connection)
    result.rows
  end

  defp create_named!(url, options), do: sql!("CREATE DATABASE #{of(url)} #{options}")
  defp sql!(sql), do: Postgrex.query!(server().admin, sql, [])
  defp template, do: server().template
  defp database_url(name), do: %{URI.parse(server().url) | path: "/" <> name} |> URI.to_string()
  defp of(url), do: url |> URI.parse() |> Map.fetch!(:path) |> String.trim_leading("/")

  defp name(kind),
    do: "spending_#{kind}_#{Base.encode16(:crypto.strong_rand_bytes(6), case: :lower)}"

  defp server, do: GenServer.call(__MODULE__, :server, 60_000)

  # Server

  @impl true
  def init(nil), do: {:ok, nil}

  @impl true
  def handle_call(:server, _from, nil) do
    url = System.get_env("TEST_DATABASE_URL") || start_container()

    {:ok, admin} =
      Postgrex.start_link(
        [pool_size: 4, queue_target: 30_000, timeout: 60_000] ++ connection_options(url)
      )

    template = name("template")
    Postgrex.query!(admin, "CREATE DATABASE #{template}", [])
    migrate(%{URI.parse(url) | path: "/" <> template} |> URI.to_string())

    # With TEST_DATABASE_URL the server outlives the run.
    ExUnit.after_suite(fn _ ->
      Postgrex.query!(admin, "DROP DATABASE #{template} WITH (FORCE)", [])
    end)

    server = %{url: url, admin: admin, template: template}
    {:reply, server, server}
  end

  def handle_call(:server, _from, server), do: {:reply, server, server}

  # What the container prints.
  @impl true
  def handle_info({port, _}, server) when is_port(port), do: {:noreply, server}

  defp migrate(url) do
    {:ok, repo} = Spending.Repo.start_link(name: nil, url: url, pool_size: 2)
    # In this process, which belongs to no instance.
    Spending.Repo.put_dynamic_repo(repo)
    Spending.Migrator.migrate(repo)
    Supervisor.stop(repo)
  end

  defp start_container do
    name = name("test") |> String.replace("_", "-")

    Port.open({:spawn_executable, System.find_executable("docker")}, [
      :binary,
      :stderr_to_stdout,
      args:
        ~w(run --rm -i --name #{name} -e POSTGRES_PASSWORD=postgres -p 127.0.0.1::5432) ++
          [@image, "sh", "-c", @script]
    ])

    # The image starts PostgreSQL once without TCP to set it up, then for good.
    wait_for(name, ~w(exec #{name} pg_isready -q -h 127.0.0.1 -U postgres), 60_000)
    {address, 0} = System.cmd("docker", ~w(port #{name} 5432/tcp))
    "postgres://postgres:postgres@#{address |> String.split("\n") |> hd()}/postgres"
  end

  defp wait_for(name, _command, ms) when ms <= 0 do
    raise "PostgreSQL container #{name} didn't start. Is Docker running?"
  end

  defp wait_for(name, command, ms) do
    case System.cmd("docker", command, stderr_to_stdout: true) do
      {_, 0} ->
        :ok

      _ ->
        Process.sleep(50)
        wait_for(name, command, ms - 100)
    end
  end

  defp connection_options(url) do
    url |> Ecto.Repo.Supervisor.parse_url() |> Keyword.delete(:scheme)
  end
end
