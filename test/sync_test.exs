defmodule Spending.SyncTest do
  @moduledoc "Staying in sync: by itself, and on demand."
  use SpendingWeb.SyncCase, async: true

  test "each connection syncs every six hours, at a minute of its own", ctx do
    for _ <- 1..3, do: connect(ctx)

    times = fn ->
      ~r/next sync by itself is on Jun (\d+), 2026 at (\d+):(\d+) (AM|PM)/
      |> Regex.scan(shown(ctx.conn, "/connections"), capture: :all_but_first)
      |> Enum.map(fn [day, hour, minute, half] ->
        hour = rem(String.to_integer(hour), 12) + if(half == "PM", do: 12, else: 0)
        time = Time.new!(hour, String.to_integer(minute), 0, {0, 6})
        DateTime.new!(Date.new!(2026, 6, String.to_integer(day)), time)
      end)
    end

    first = times.()
    assert length(first) == 3
    assert length(Enum.uniq(first)) > 1
    now = TestClock.now(ctx.app.clock)
    assert Enum.all?(first, &(DateTime.diff(&1, now) in 1..(6 * 3600)))

    before = asked(ctx)
    soonest = Enum.min(first, DateTime)
    TestClock.set(ctx.app.clock, DateTime.add(soonest, -1))
    Process.sleep(200)
    assert asked(ctx) == before

    TestClock.set(ctx.app.clock, soonest)
    until(fn -> asked(ctx) > before end)
    settle(ctx)
    TestClock.set(ctx.app.clock, Enum.max(first, DateTime))
    until(fn -> asked(ctx) == before + 3 end)
    settle(ctx)
    assert times.() == Enum.map(first, &DateTime.add(&1, 6, :hour))
    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  test "what is new comes in by itself, and each Account says when it last updated", ctx do
    connect(ctx)
    assert account_page(ctx.conn, "Checking") =~ "Updated Jun 15, 2026 at 9:00 AM"

    TestClock.advance(ctx.app.clock, hour: -1)
    buy(ctx, "Corner Market", amount: "-12.50")
    TestClock.advance(ctx.app.clock, hour: 1)
    sync_after(ctx, hour: 6)

    page = account_page(ctx.conn, "Checking")
    assert page =~ "Updated Jun 15, 2026 at 3:00 PM"
    assert page =~ "$87.50"
    assert page =~ "Corner Market"
    assert shown(ctx.conn, "/connections") =~ "Checking Updated Jun 15, 2026 at 3:00 PM"
  end

  test "syncing again changes nothing", ctx do
    for day <- 1..60//7, do: buy(ctx, "Day #{day}.", on: Date.add(~D[2026-06-15], -day))
    buy(ctx, "Coffee", pending: true)
    # Not even a date
    buy(ctx, "Hold", pending: true, transacted_at: nil)
    connect(ctx)
    list = shown(ctx.conn, "/transactions")
    before = asked(ctx)
    for _ <- 1..3, do: sync_now(ctx)
    assert asked(ctx) == before + 3
    assert shown(ctx.conn, "/transactions") == list
    for _ <- 1..5, do: sync_after(ctx, hour: 6)
    assert shown(ctx.conn, "/transactions") == list
  end

  test "Sync now brings in what is new at once, until today's syncs are used up", ctx do
    connect(ctx)
    buy(ctx, "Bakery")
    sync_now(ctx)
    assert shown(ctx.conn, "/transactions") =~ "Bakery"

    TestClock.advance(ctx.app.clock, minute: 30)

    for _ <- 1..30, do: sync_now(ctx)
    page = shown(ctx.conn, "/connections")

    assert page =~
             "Today's syncs are used up. The next one is possible on Jun 16, 2026 at 9:00 AM."

    used = asked(ctx)
    assert used < 24
    sync_now(ctx)
    assert asked(ctx) == used

    # It waits by itself too, then carries on.
    TestClock.set(ctx.app.clock, ~U[2026-06-16 08:59:00.000000Z])
    Process.sleep(200)
    assert asked(ctx) == used
    buy(ctx, "Florist")
    sync_after(ctx, minute: 1)
    assert shown(ctx.conn, "/transactions") =~ "Florist"
    refute shown(ctx.conn, "/connections") =~ "used up"
    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  test "nobody can sync another's connection", ctx do
    connect(ctx)
    {:ok, view, _} = live(ctx.conn, "/connections")

    [id] =
      view
      |> element("button", "Sync now")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.attribute("phx-value-id")

    before = asked(ctx)
    {:ok, bens, _} = live(sign_in(ctx.app, "ben"), "/connections")
    Process.flag(:trap_exit, true)
    catch_exit(render_click(bens, "sync", %{"id" => id}))
    Process.sleep(100)
    assert asked(ctx) == before
  end
end
