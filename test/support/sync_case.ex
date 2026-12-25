defmodule SpendingWeb.SyncCase do
  @moduledoc """
  For tests of what a sync brings in: `use SpendingWeb.SyncCase, async: true`.
  Ana's bank has one account, not connected yet. Every test gets, as `ctx`,
  `app`, `simplefin`, `bank`, `account` and `conn`, which the functions here take.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  alias Spending.{StandInSimpleFIN, TestClock}

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.SyncCase
    end
  end

  setup ctx do
    app = start_spending(config: ctx[:config] || [])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, name: "Checking", balance: "100")
    conn = sign_in(app, "ana")
    %{app: app, simplefin: app.simplefin, bank: bank, account: account, conn: conn}
  end

  def connect(ctx), do: connect_simplefin(ctx.conn, StandInSimpleFIN.setup_token(ctx.simplefin))

  def buy(ctx, description, fields \\ []) do
    fields = [description: description, amount: "-1"] ++ fields
    StandInSimpleFIN.add_transaction(ctx.simplefin, ctx.account, fields)
  end

  def shown(conn, path) do
    {:ok, _, html} = live(conn, path)

    html
    |> String.replace("<", " <")
    |> LazyHTML.from_document()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  def asked(ctx), do: length(StandInSimpleFIN.requests(ctx.simplefin, :accounts))

  # Moves the clock and waits for the sync that is then due.
  def sync_after(ctx, duration) do
    before = asked(ctx)
    TestClock.advance(ctx.app.clock, duration)
    until(fn -> asked(ctx) > before end)
    settle(ctx)
  end

  def settle(ctx), do: until(fn -> not (shown(ctx.conn, "/connections") =~ "Syncing") end)

  def sync_now(ctx) do
    {:ok, view, _} = live(ctx.conn, "/connections")
    # The event itself, as one that fell due by itself may be on its way.
    [id] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[phx-click=sync]")
      |> LazyHTML.attribute("phx-value-id")

    render_click(view, "sync", %{"id" => id})
    settle(ctx)
  end

  # When each Connection is synced next by itself, in June.
  def next_syncs(ctx) do
    ~r/next sync by itself is on Jun (\d+), 2026 at (\d+):(\d+) (AM|PM)/
    |> Regex.scan(shown(ctx.conn, "/connections"), capture: :all_but_first)
    |> Enum.map(fn [day, hour, minute, half] ->
      hour = rem(String.to_integer(hour), 12) + if(half == "PM", do: 12, else: 0)
      time = Time.new!(hour, String.to_integer(minute), 0, {0, 6})
      DateTime.new!(Date.new!(2026, 6, String.to_integer(day)), time)
    end)
  end

  def account_page(conn, name) do
    {:ok, view, _} = live(conn, "/")

    [path] =
      view
      |> element("#accounts a", name)
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("href")

    shown(conn, path)
  end

  def count(text, part), do: length(String.split(text, part)) - 1

  def restart(ctx, meanwhile) do
    # Open pages may go down with it.
    Process.flag(:trap_exit, true)
    stop_spending(ctx.app)
    meanwhile.()
    app = start_spending(database: ctx.app.database, hub: ctx.app.hub, simplefin: ctx.simplefin)
    %{ctx | app: app, conn: sign_in(app, "ana")}
  end
end
