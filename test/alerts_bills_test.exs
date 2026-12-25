defmodule Spending.AlertsBillsTest do
  @moduledoc "What a User is told about their bills."
  use SpendingWeb.RecurringCase, async: true
  import SpendingWeb.AlertCase

  # June 15
  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    conn = sign_in(app, "ana")
    %{app: app, conn: conn, account: add_account(conn, name: "House")}
  end

  test "one that is due in the next days, and again the next time", ctx do
    repeat(ctx, "Water", ["50"], ~w(2026-03-19 2026-04-19 2026-05-19))
    assert alerts(ctx.conn) == []
    TestClock.advance(ctx.app.clock, day: 1)
    assert alerts(ctx.conn) == [{"due", "Water, $50.00, is due on Jun 19, 2026."}]

    dismiss(ctx.conn, "due")
    TestClock.advance(ctx.app.clock, day: 2)
    assert alerts(ctx.conn) == []
    repeat(ctx, "Water", ["50"], ~w(2026-06-18))
    assert alerts(ctx.conn) == []
    TestClock.advance(ctx.app.clock, day: 28)
    assert ["Water, $50.00, is due on Jul 1" <> _] = alerts(ctx.conn, "due")

    choose(ctx.conn, bill_days: "1")
    assert alerts(ctx.conn) == []
  end

  test "an open page is told by itself once one comes due", ctx do
    repeat(ctx, "Water", ["50"], ~w(2026-03-19 2026-04-19 2026-05-19))
    {:ok, overview, _} = live(ctx.conn, "/")
    refute has_element?(overview, "#alerts-strip")
    TestClock.advance(ctx.app.clock, day: 1)
    until(fn -> has_element?(overview, "#alerts-strip", "Water, $50.00, is due") end)
  end

  test "one that didn't come, but no paycheck", ctx do
    days = ~w(2026-02-05 2026-03-05 2026-04-05 2026-05-05)
    repeat(ctx, "Gym", ["30"], days)
    repeat(ctx, "Pay", ["2000"], days, "credit")
    text = "Gym was expected on Jun 5, 2026, but hasn't come."
    assert alerts(ctx.conn) == [{"missed", text}]
    dismiss(ctx.conn, "missed")
    TestClock.advance(ctx.app.clock, day: 1)
    assert alerts(ctx.conn) == []
    repeat(ctx, "Gym", ["30"], ~w(2026-06-16))
    assert alerts(ctx.conn) == []
  end

  test "one that went up, for a month, and one that is new", ctx do
    add_transaction(ctx.conn, ctx.account, date: "2025-10-01")
    old = ~w(2026-01-10 2026-02-10 2026-03-10 2026-04-10 2026-05-10)
    repeat(ctx, "Films", ["10"], old)
    repeat(ctx, "Films", ["12"], ~w(2026-06-10))
    repeat(ctx, "Music", ["9"], ~w(2026-04-08 2026-05-08 2026-06-08))

    assert alerts(ctx.conn) == [
             {"rise", "Films went up from $10.00 to $12.00 on Jun 10, 2026."},
             {"new", "Music is new: $9.00, every month."}
           ]

    dismiss(ctx.conn, "rise")
    dismiss(ctx.conn, "new")
    TestClock.advance(ctx.app.clock, day: 10)
    repeat(ctx, "Music", ["9"], ~w(2026-06-25))
    assert alerts(ctx.conn) == []
  end

  test "a large one that comes again and again is only told as a bill", ctx do
    repeat(ctx, "Rent", ["1500"], ~w(2026-04-12 2026-05-12))
    assert alerts(ctx.conn) == []
    [path] = repeat(ctx, "Rent", ["1500"], ~w(2026-06-12))
    assert alerts(ctx.conn, "large") == []
    {:ok, view, _} = live(ctx.conn, bill(ctx.conn, "Rent").path)
    view |> element("button", "Not recurring") |> render_click()
    assert ["$1,500.00 went out" <> _] = alerts(ctx.conn, "large")
    assert has_element?(elem(live(ctx.conn, "/alerts"), 1), "#alerts a[href='#{path}']")
  end
end
