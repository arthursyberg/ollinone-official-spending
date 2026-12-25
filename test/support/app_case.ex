defmodule SpendingWeb.AppCase do
  @moduledoc """
  For every seam 1 test: `use SpendingWeb.AppCase, async: true`.

      app = start_spending()
      conn = sign_in(app, "ana")
      {:ok, view, html} = live(conn, "/")

  `start_spending/1` starts a whole Spending for this test: its own database, a
  clock that stands still (`app.clock`), a stand-in Hub (`app.hub`) and a stand-in
  SimpleFIN (`app.simplefin`). Requests and pages from this test go to it, so
  tests share nothing and all files run at once. Always pass `async: true`.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest, only: [get: 2]
  import Phoenix.LiveViewTest, only: [live: 2]

  alias Phoenix.LiveViewTest.ClientProxy

  alias Spending.{
    Instance,
    StandInHub,
    StandInSimpleFIN,
    TestBrowser,
    TestClock,
    TestDatabase
  }

  @endpoint SpendingWeb.Endpoint
  @client_id "fyi.ollinone.spending"
  # For a busy machine: whatever waits returns as soon as it can.
  @patience_ms 60_000
  # A test of what open pages are told has 14.
  @most_open 15

  using do
    quote do
      @endpoint SpendingWeb.Endpoint

      use SpendingWeb, :verified_routes
      import Plug.Conn
      import Phoenix.ConnTest, except: [assert_error_sent: 2]
      import Phoenix.LiveViewTest
      import SpendingWeb.AppCase
      alias Spending.{StandInHub, StandInSimpleFIN, TestBrowser, TestClock, TestDatabase}
    end
  end

  @doc """
  Starts Spending and waits until its database is migrated. Options:

    * `:database` - `:migrated` (default), `:empty`, `:unreachable` or a URL,
      such as `app.database` to start again on the same data
    * `:hub` - a `StandInHub` to share, or `:unreachable`; a new one by default
    * `:simplefin` - a `StandInSimpleFIN` to share; a new one by default
    * `:clock` - a `TestClock`; the Hub's by default
    * `:config` - other `Spending.Config` fields
    * `:serve` - `true` also serves it over HTTPS at `app.url`, for a real browser
      (`SpendingWeb.BrowserCase`) or a raw request
    * `:wait` - `false` returns before the migrations have run

  With several running, requests go to the one started last or passed to `use_app/1`.
  """
  def start_spending(opts \\ []) do
    clock = opts[:clock] || clock_of(opts[:hub]) || TestClock.new()
    hub = opts[:hub] || start_hub(clock: clock)
    simplefin = opts[:simplefin] || start_simplefin(clock: clock)
    database = database(opts[:database] || :migrated)
    receipts = receipts_path(database)
    n = System.unique_integer([:positive])

    {url, server, served} =
      if opts[:serve], do: serve(n), else: {SpendingWeb.Endpoint.url(), nil, nil}

    config =
      struct!(
        Spending.Config,
        [
          app_url: url,
          session_check_ms: 20,
          updates_wait_ms: 20,
          jobs_shutdown_ms: 50,
          starting_wait_ms: @patience_ms,
          sync_check_ms: 50,
          database_url: database,
          client_id: @client_id,
          client_secret: "test-client-secret",
          secret: String.duplicate("5", 64),
          test_simplefin_url: simplefin.url,
          receipts_path: receipts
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
      app = %{
        instance: instance,
        id: n,
        clock: clock,
        hub: hub,
        simplefin: simplefin,
        database: database,
        receipts: receipts,
        url: url,
        server: server,
        served: served
      }

      use_app(app)
      if served, do: Agent.update(served, fn _ -> instance end)

      if opts[:wait] != false and database != unreachable_database() and
           not Instance.await_ready(instance, @patience_ms) do
        raise "Spending didn't get its database migrated (TEST_LOG=info shows why)"
      end

      app
    end)
  end

  @doc "Sends this test's requests to `app` from here on."
  def use_app(app), do: Instance.put(app.instance)

  @doc "Stops Spending as a restart would. Its database stays until the test ends."
  def stop_spending(app) do
    # Open pages may go down with it, while they read the database.
    Process.flag(:trap_exit, true)
    stop_supervised!(app.id)
  end

  @doc """
  As in `Phoenix.ConnTest`, but in a process of its own. That one takes any message like
  a response for the response, and an open page of the test that is just redirected, as
  what it is about is gone, sends one.
  """
  def assert_error_sent(status, request) do
    fn -> Phoenix.ConnTest.assert_error_sent(status, request) end
    |> Task.async()
    |> Task.await(:infinity)
  end

  @doc """
  Cuts every connection to an app started with `serve: true`, runs `meanwhile`, and
  only then lets browsers reach it again.
  """
  def cut_off(%{server: server, served: served, instance: instance}, meanwhile) do
    Agent.update(served, fn _ -> nil end)
    {:ok, connections} = ThousandIsland.connection_pids(server)
    for pid <- connections, do: Process.exit(pid, :kill)
    result = meanwhile.()
    Agent.update(served, fn _ -> instance end)
    result
  end

  @doc "Starts a stand-in Hub. Options: `:clock`."
  def start_hub(opts \\ []) do
    clock = opts[:clock] || TestClock.new()
    id = System.unique_integer([:positive])
    StandInHub.hub(start_supervised!({StandInHub, clock: clock}, id: id))
  end

  @doc "Starts a stand-in SimpleFIN. Options: `:clock`."
  def start_simplefin(opts \\ []) do
    clock = opts[:clock] || TestClock.new()
    id = System.unique_integer([:positive])
    StandInSimpleFIN.simplefin(start_supervised!({StandInSimpleFIN, clock: clock}, id: id))
  end

  @doc """
  Signs a User in through the stand-in Hub, which gets one of that name if it
  has none, and returns a `conn` to open any page with: `live(conn, "/")`. Keep
  using that same `conn`: it is as if each page load just came back from the Hub.

  To test what a browser does over time, use `Spending.TestBrowser`.
  """
  def sign_in(app, username) do
    browser = app |> TestBrowser.new() |> TestBrowser.sign_in(username, follow: false)
    browser.conn
  end

  @doc """
  Adds a Manual Account as a User does and returns its page's path. Fields:
  `:name`, `:currency` and `:starting_balance`.
  """
  def add_account(conn, fields \\ []) do
    {:ok, view, _} = live(conn, "/accounts/new")
    fields = Map.merge(%{name: "Wallet"}, Map.new(fields))

    {:error, {:live_redirect, %{to: path}}} =
      submit(view, "#account", account: as_text(fields, :starting_balance))

    path
  end

  @doc "Shares the Account at that path with the User of that username, who has signed in before."
  def share(conn, account, username) do
    {:ok, view, _} = live(conn, account <> "/share")
    submit(view, "#share", share: %{username: username})
    close(view)
  end

  @doc "Stops sharing it with the first one it is shared with."
  def stop_sharing(conn, account) do
    {:ok, view, _} = live(conn, account <> "/share")

    view
    |> Phoenix.LiveViewTest.element("#viewers li:first-child button")
    |> Phoenix.LiveViewTest.render_click()

    close(view)
  end

  @doc "Moves the User to another time zone, as they do in Settings."
  def change_time_zone(conn, zone) do
    {:ok, view, _} = live(conn, "/settings")
    submit(view, "#settings", settings: %{time_zone: zone})
    close(view)
  end

  @doc """
  Pastes a setup token of `StandInSimpleFIN.setup_token/2` as a User does, and
  waits until the first sync has brought everything in. Returns the page.
  """
  def connect_simplefin(conn, token) do
    {:ok, view, _} = live(conn, "/connections")
    before = finished_syncs(view)

    view
    |> Phoenix.LiveViewTest.form("#connect", connection: %{token: token})
    |> Phoenix.LiveViewTest.render_submit()

    until(fn -> finished_syncs(view) > before end)
    view
  end

  defp finished_syncs(view) do
    view
    |> Phoenix.LiveViewTest.render()
    |> String.split("All your history is in")
    |> length()
  end

  @doc """
  Adds a Transaction to the Account at that path and returns its own page's path.
  Fields: `:description`, `:amount`, `:direction` (`"debit"`, the default, or
  `"credit"`), `:date` (today) and `:category`, as the form has it
  (`"Eating out › Coffee"`).
  """
  def add_transaction(conn, account, fields \\ []) do
    ids = fn ->
      conn
      |> read_page(account)
      |> LazyHTML.from_document()
      |> LazyHTML.query("#transactions a")
      |> LazyHTML.attribute("href")
    end

    before = ids.()
    {:ok, view, _} = live(conn, account <> "/transactions/new")
    fields = Map.merge(%{description: "Something", amount: "1"}, Map.new(fields))

    fields =
      case Map.pop(fields, :category) do
        {nil, fields} -> fields
        {name, fields} -> Map.put(fields, :edit, %{category_id: option(view, name)})
      end

    {:error, {:live_redirect, _}} =
      submit(view, "#transaction", transaction: as_text(fields, :amount))

    List.first(ids.() -- before)
  end

  @doc """
  Adds a Category as a User does and returns its page's path. Fields: `:name`,
  `:color`, `:icon` and `:parent`, a Category's name.
  """
  def add_category(conn, fields \\ []) do
    {:ok, view, _} = live(conn, "/categories/new")
    fields = Map.merge(%{name: "Something", color: "1", icon: "gift"}, Map.new(fields))
    {parent, fields} = Map.pop(fields, :parent)
    fields = if parent, do: Map.put(fields, :parent_id, option(view, parent)), else: fields
    name = if parent, do: "#{parent} › #{fields.name}", else: fields.name

    {:error, {:live_redirect, _}} = submit(view, "#category", category: fields)
    "/categories/" <> category_id(conn, name)
  end

  @doc "The id of the Category with that name, such as `\"Eating out › Coffee\"`, for a User who hasn't hidden it."
  def category_id(conn, name) do
    conn
    |> read_page("/categories")
    |> LazyHTML.from_document()
    |> LazyHTML.query(~s([data-category="#{name}"]))
    |> LazyHTML.attribute("id")
    |> then(fn ["category-" <> id] -> id end)
  end

  @doc "The value of the option with that text on the page."
  def option(view, text) do
    view
    |> Phoenix.LiveViewTest.render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("option")
    |> Enum.find(&(String.trim(LazyHTML.text(&1)) == text))
    |> then(&(&1 || raise("no option #{text}")))
    |> LazyHTML.attribute("value")
    |> hd()
  end

  # The forms' names for amounts, which are text until they are read.
  defp as_text(fields, name) do
    case Map.pop(fields, name) do
      {nil, fields} -> fields
      {amount, fields} -> Map.put(fields, :"#{name}_text", amount)
    end
  end

  defp submit(view, form, fields),
    do: view |> Phoenix.LiveViewTest.form(form, fields) |> Phoenix.LiveViewTest.render_submit()

  @doc """
  Opens the page, closes it again and returns its HTML. An open page loads again after every
  change, so one that nobody looks at any more makes all that follows in the test slower.
  """
  def read_page(conn, path) do
    few_open!()
    {:ok, view, html} = live(conn, path)
    close(view)
    html
  end

  @doc """
  Opens a page for one look or one thing to do there, and closes it when the next one is
  opened like that: `conn |> once("/rules") |> element("#undo") |> render_click()`. Use
  `live/2` for one that is to stay open while something else happens.
  """
  def once(conn, path) do
    if view = Process.delete(:page_opened_once), do: close(view)
    few_open!()
    {:ok, view, _} = live(conn, path)
    Process.put(:page_opened_once, view)
    view
  end

  # So that no test gets slow that way without anybody seeing why
  defp few_open! do
    {:links, links} = Process.info(self(), :links)

    open =
      Enum.count(links, fn link ->
        with true <- is_pid(link),
             {:dictionary, about} <- Process.info(link, :dictionary),
             do: match?({ClientProxy, _, _}, about[:"$initial_call"]),
             else: (_ -> false)
      end)

    if open > @most_open do
      raise "This test has #{open} pages open, which all load again after each change. " <>
              "Open those it only looks at with once/2, or close/1 them."
    end
  end

  @doc "Closes a page, as a User closes its tab. It may have gone by itself."
  def close(view) do
    # The test is linked to it, and goes on.
    {_, _, proxy} = view.proxy
    Process.unlink(proxy)
    GenServer.stop(view.pid, {:shutdown, :closed})
    :ok
  catch
    :exit, _ -> :ok
  end

  @doc "Waits until `fun` returns something true, for what Spending does by itself."
  def until(fun), do: until(fun, System.monotonic_time(:millisecond) + @patience_ms)

  defp until(fun, deadline) do
    cond do
      fun.() -> :ok
      System.monotonic_time(:millisecond) > deadline -> ExUnit.Assertions.flunk("waited too long")
      true -> Process.sleep(20) && until(fun, deadline)
    end
  end

  # The address is part of the config, so the listener comes before the app.
  defp serve(n) do
    {:ok, served} = start_supervised({Agent, fn -> nil end}, id: {:served, n})
    certificate = [digest: :sha256, key: :public_key.generate_key({:namedCurve, :secp256r1})]
    chain = %{root: certificate, intermediates: [], peer: certificate}

    %{server_config: tls} =
      :public_key.pkix_test_data(%{server_chain: chain, client_chain: chain})

    server =
      start_supervised!(
        {Bandit,
         plug: fn conn, _ ->
           # Nothing, not even an answer, while it is cut off
           instance = Agent.get(served, & &1) || Process.exit(self(), :kill)
           Instance.put(instance)

           conn
           |> Plug.Conn.register_before_send(&own_long_poll(&1, instance))
           |> SpendingWeb.Endpoint.call(SpendingWeb.Endpoint.init([]))
         end,
         scheme: :https,
         ip: :loopback,
         port: 0,
         startup_log: false,
         thousand_island_options: [
           num_acceptors: 2,
           transport_options: Keyword.take(tls, [:cert, :key])
         ]},
        id: {:serve, n}
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    {"#{SpendingWeb.Endpoint.url()}:#{port}", server, served}
  end

  # Phoenix keeps a page that long polls in a process that nothing leads from to this app.
  # Its first answer has a token, in which that process is.
  defp own_long_poll(%{request_path: "/live/longpoll", status: 200} = conn, instance) do
    with %{"status" => 410, "token" => token} <-
           conn.resp_body |> IO.iodata_to_binary() |> Jason.decode!() do
      [_, data, _] = String.split(token, ".")
      data = data |> Base.url_decode64!(padding: false) |> :erlang.binary_to_term()
      {{:v1, _, pid, _}, _, _} = data

      :sys.replace_state(pid, fn state ->
        Instance.put(instance)
        state
      end)
    end

    conn
  end

  defp own_long_poll(conn, _instance), do: conn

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

  # The same one after a restart on the same database
  defp receipts_path(database) do
    path = Path.join(System.tmp_dir!(), "receipts-" <> Path.basename(URI.parse(database).path))

    ExUnit.Callbacks.on_exit(fn ->
      # A test may have left it so that nothing in it can be deleted.
      File.chmod(path, 0o700)
      File.rm_rf!(path)
    end)

    path
  end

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
