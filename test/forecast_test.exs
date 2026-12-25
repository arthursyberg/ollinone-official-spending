defmodule Spending.ForecastTest do
  @moduledoc "What each Account may come to in the next 12 months."
  use SpendingWeb.ForecastCase, async: true

  test "is what repeats and what is typical, from the balance now, for 12 months", ctx do
    ctx = household(ctx)
    view = open(ctx.conn, "/forecast")

    assert %{
             "Jun 15, 2026" => ["$500.00"],
             # Seven days of 3
             "Jun 22, 2026" => ["$479.00"],
             # The day before the pay
             "Jun 30, 2026" => ["$455.00"],
             # The payday, which no week falls on
             "Jul 1, 2026" => ["$1,452.00"],
             # 1000 in, 700 out and 21 days
             "Jul 6, 2026" => ["$737.00"],
             # Twelve of each, and 365 days
             "Jun 15, 2027" => ["$3,005.00"]
           } = points(view)

    assert [row] = rows(view)
    assert row =~ "House"
    assert row =~ "Lowest around Jun 30, 2026: $455.00"
    assert row =~ "$3,005.00"
    refute row =~ "below zero"

    shown = shown(ctx.conn, "/forecast")
    assert shown =~ "estimate"
    assert shown =~ "$90.00 in 30 days"
  end

  test "what else is typical needs 30 days, and one unusual purchase isn't", ctx do
    ctx = quiet(ctx, "1000")
    add_transaction(ctx.conn, ctx.account, description: "A", amount: "30", date: "2026-05-18")
    assert %{"Jun 15, 2027" => ["$970.00"]} = points(open(ctx.conn, "/forecast"))
    assert shown(ctx.conn, "/forecast") =~ "once there are 30 days of Transactions"

    # Now for exactly 30 days: 60 of them, which is 2 a day
    add_transaction(ctx.conn, ctx.account, description: "B", amount: "30", date: "2026-05-17")
    assert %{"Jun 22, 2026" => ["$926.00"]} = points(open(ctx.conn, "/forecast"))

    # Two more times 30 days, with 60 and 600
    add_transaction(ctx.conn, ctx.account, description: "C", amount: "60", date: "2026-05-01")
    add_transaction(ctx.conn, ctx.account, description: "D", amount: "600", date: "2026-03-18")
    assert %{"Jun 22, 2026" => ["$266.00"]} = points(open(ctx.conn, "/forecast"))
  end

  test "a bill that is late still comes, and one that isn't recurring doesn't", ctx do
    ctx = quiet(ctx, "1000")
    repeat(ctx, "Gym", ["30"], ~w(2026-03-13 2026-04-13 2026-05-13))
    # Twelve more after the one of June 13
    assert %{"Jun 15, 2026" => ["$910.00"], "Jun 22, 2026" => ["$880.00"]} =
             points(open(ctx.conn, "/forecast"))

    view = open(ctx.conn, bill(ctx.conn, "Gym").path)
    view |> element("button", "Not recurring") |> render_click()
    # Then it is typical: 30 in 30 days
    assert %{"Jun 22, 2026" => ["$903.00"]} = points(open(ctx.conn, "/forecast"))
  end
end
