defmodule Spending.BrowserDuplicatesTest do
  @moduledoc "Pending purchases and possible duplicates in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Zorblax", "Corner Bistro", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{simplefin: simplefin} = app
    bank = StandInSimpleFIN.add_bank(simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(simplefin, bank, name: "Zorblax", balance: "1000")
    fields = [description: "Corner Bistro", amount: "-20"]

    id = StandInSimpleFIN.add_transaction(simplefin, account, [pending: true] ++ fields)
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    connect_simplefin(ana, StandInSimpleFIN.setup_token(simplefin))
    StandInSimpleFIN.settle_transaction(simplefin, account, id, amount: "-24")
    StandInSimpleFIN.add_transaction(simplefin, account, fields)
    # The next sync is due by itself.
    TestClock.advance(app.clock, hour: 6)
    until(fn -> SpendingWeb.SyncCase.shown(ana, "/review") =~ "Possible duplicates" end)
    page = browser_sign_in(conn, app, "ana")
    %{page: page, mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(page, mode) do
    page
    |> click_link("header nav a", "Transactions")
    |> click_link(".within a", "To Review")
    |> assert_has(".duplicate li", count: 2)
    |> screen("duplicates", mode)
    |> click(".duplicate > p a")
    |> assert_has("#bank", text: "Pending")
    |> assert_has(".duplicate li", count: 2)
    |> screen("duplicates-transaction", mode)
    |> click(".duplicate li:first-child button")
    |> refute_has(".duplicate")
    |> refute_has("#bank", text: "Pending")
    |> click("header nav a[href='/transactions']")
    |> assert_has("#transactions li", count: 2)
    |> screen("duplicates-done", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
