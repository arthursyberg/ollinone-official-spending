defmodule SpendingWeb.AppCase do
  @moduledoc """
  For every seam 1 test: `use SpendingWeb.AppCase, async: true`.

      app = start_spending()
      {:ok, view, html} = live(build_conn(), "/")

  `start_spending/1` starts a whole Spending for this test: its own database, a
  clock that stands still (`app.clock`) and a stand-in Hub (`app.hub`). Requests
  and pages from this test go to it, so tests share nothing and all files run
  at once. Always pass `async: true`.
  """
  use ExUnit.CaseTemplate

  alias Spending.{Instance, StandInHub, TestClock, TestDatabase}

  @endpoint SpendingWeb.Endpoint
  @client_id "fyi.ollinone.spending"

  using do
    quote do
      @endpoint SpendingWeb.Endpoint

      use SpendingWeb, :verified_routes
      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import SpendingWeb.AppCase
      alias Spending.{StandInHub, TestClock, TestDatabase}
    end
  end

  @doc """
  Starts Spending and waits until its database is migrated. Options:

    * `:database` - `:migrated` (default), `:empty`, `:unreachable` or a URL,
      such as `app.database` to start again on the same data
    * `:hub` - a `StandInHub` to share, or `:unreachable`; a new one by default
    * `:clock` - a `TestClock`; the Hub's by default
    * `:config` - other `Spending.Config` fields
    * `:wait` - `false` returns before the migrations have run

  With several running, requests go to the one started last or passed to `use_app/1`.
  """
  def start_spending(opts \\ []) do
    clock = opts[:clock] || clock_of(opts[:hub]) || TestClock.new()
    hub = opts[:hub] || start_hub(clock: clock)
    database = database(opts[:database] || :migrated)
    n = System.unique_integer([:positive])

    config =
      struct!(
        Spending.Config,
        [
          app_url: SpendingWeb.Endpoint.url(),
          database_url: database,
          client_id: @client_id,
          client_secret: "test-client-secret",
          secret: String.duplicate("5", 64)
        ] ++ hub_config(hub)
      )
      |> struct!(opts[:config] || [])

    if hub != :unreachable, do: StandInHub.register_app(hub, config)

    start_supervised!(
      {Instance,
       config: config, now: fn -> TestClock.now(clock) end, repo: :"spending_test_repo_#{n}"},
      id: n
    )
    |> Process.info({:dictionary, :spending_instance})
    |> then(fn {_, instance} ->
      app = %{instance: instance, id: n, clock: clock, hub: hub, database: database}
      use_app(app)

      if opts[:wait] != false and database != unreachable_database() and
           not Instance.await_ready(instance, 10_000) do
        raise "Spending didn't get its database migrated (TEST_LOG=info shows why)"
      end

      app
    end)
  end

  @doc "Sends this test's requests to `app` from here on."
  def use_app(app), do: Instance.put(app.instance)

  @doc "Stops Spending as a restart would. Its database stays until the test ends."
  def stop_spending(app), do: stop_supervised!(app.id)

  @doc "Starts a stand-in Hub. Options: `:clock`."
  def start_hub(opts \\ []) do
    clock = opts[:clock] || TestClock.new()
    id = System.unique_integer([:positive])
    StandInHub.hub(start_supervised!({StandInHub, clock: clock}, id: id))
  end

  @doc """
  Serves `app` over HTTPS for a real browser and returns the port. Not needed
  for `Phoenix.ConnTest` and `Phoenix.LiveViewTest`.

  The browser must open `app.instance.config.app_url`, or live pages can't
  connect. Start Chromium with
  `--host-resolver-rules=MAP spending.hub.test 127.0.0.1:<port>` and let it
  ignore certificate errors.
  """
  def serve(app) do
    certificate = [digest: :sha256, key: :public_key.generate_key({:namedCurve, :secp256r1})]
    chain = %{root: certificate, intermediates: [], peer: certificate}

    %{server_config: tls} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    server =
      start_supervised!(
        {Bandit,
         plug: fn conn, _ ->
           use_app(app)
           SpendingWeb.Endpoint.call(conn, SpendingWeb.Endpoint.init([]))
         end,
         scheme: :https,
         ip: :loopback,
         port: 0,
         startup_log: false,
         thousand_island_options: [
           num_acceptors: 2,
           transport_options: Keyword.take(tls, [:cert, :key])
         ]},
        id: {:serve, app.id}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    port
  end

  @doc "The Hub sends `app` a Notice. Arguments are `StandInHub.signed_notice/3`'s."
  def send_notice(app, notice \\ %{}, opts \\ []) do
    {body, headers} = StandInHub.signed_notice(app.hub, notice, opts)

    Phoenix.ConnTest.build_conn()
    |> Plug.Conn.put_req_header("content-type", "application/json")
    |> then(
      &Enum.reduce(headers, &1, fn {k, v}, conn -> Plug.Conn.put_req_header(conn, k, v) end)
    )
    |> Phoenix.ConnTest.dispatch(@endpoint, :post, "/ollinone/notices", body)
  end

  # Nothing listens on port 1, so connections are refused at once.
  defp unreachable_database, do: "postgres://spending:spending@127.0.0.1:1/spending"

  defp database(:unreachable), do: unreachable_database()
  defp database(url) when is_binary(url), do: url
  defp database(kind), do: TestDatabase.create!(kind)

  defp clock_of(%{clock: clock}), do: clock
  defp clock_of(_), do: nil

  defp hub_config(:unreachable) do
    [
      issuer: "https://hub.hub.test/oidc",
      discovery_url: "http://127.0.0.1:1/oidc/.well-known/openid-configuration",
      notice_key: Base.encode64(:binary.copy(<<0>>, 32))
    ]
  end

  defp hub_config(hub), do: Map.to_list(Map.take(hub, [:issuer, :discovery_url, :notice_key]))
end
