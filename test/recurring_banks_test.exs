defmodule Spending.RecurringBanksTest do
  @moduledoc "Recurring Transactions from a bank: renamed ones, late banks and Accounts that come back."
  use SpendingWeb.ReconnectCase, async: true
  import SpendingWeb.RecurringCase, only: [bill: 2, bills: 1]

  defp gym(ctx) do
    for day <- [~D[2026-04-10], ~D[2026-05-10], ~D[2026-06-10]],
        do: buy(ctx, "CITY GYM 0042", amount: "-30", on: day)

    connect(ctx)
  end

  defp dismiss(ctx, name),
    do:
      ctx.conn
      |> open(bill(ctx.conn, name).path)
      |> element("button", "Not recurring")
      |> render_click()

  test "renaming one of its Transactions doesn't take that one out", ctx do
    gym(ctx)

    path =
      ctx.conn
      |> open("/transactions")
      |> render()
      |> query("#transactions a")
      |> LazyHTML.attribute("href")
      |> hd()

    ctx.conn |> open(path) |> form("#edit", edit: %{name: "Climbing"}) |> render_submit()
    assert %{next: "Jul 10, 2026"} = bill(ctx.conn, "Climbing")
    assert length(bills(ctx.conn)) == 1
  end

  test "one hasn't failed to come while its bank says nothing", ctx do
    gym(ctx)
    # The last answer was on Jun 15.
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
    TestClock.advance(ctx.app.clock, day: 32)
    settle(ctx)
    refute bill(ctx.conn, "City Gym").text =~ "hasn't come"
  end

  test "a dismissed one stays so when its Account comes back under another id", ctx do
    gym(ctx)
    dismiss(ctx, "City Gym")
    disconnect(ctx)
    ctx = renew(ctx)
    connect(ctx)
    assert [_] = accounts(ctx.conn)
    assert bills(ctx.conn) == []
    assert shown(ctx.conn, "/recurring") =~ "City Gym"
  end

  test "and when its User says that its Account is an earlier one", ctx do
    connect(ctx)
    [{_, earlier}] = accounts(ctx.conn)
    disconnect(ctx)
    ctx = renew(ctx)
    connect(ctx)
    [_, {_, new}] = accounts(ctx.conn)

    for n <- 0..3 do
      if n > 0, do: sync_after(ctx, day: 7)
      buy(ctx, "CITY GYM 0042", amount: "-30", on: ago(ctx, 0))
      sync_now(ctx)
    end

    dismiss(ctx, "City Gym")
    ctx.conn |> open(new) |> element("button", "It's the same") |> render_click()
    until(fn -> match?([{_, ^earlier}], accounts(ctx.conn)) end)
    assert bills(ctx.conn) == []
    assert shown(ctx.conn, "/recurring") =~ "City Gym"
  end
end
