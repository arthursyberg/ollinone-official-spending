defmodule Spending.BrowserAlertsTest do
  @moduledoc "Alerts in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Sign in again.", "Wallet", "Sofa", "Daily", "Water", "USD"] ++
         Enum.map(1..12, &Calendar.strftime(Date.new!(2026, &1, 1), "%b"))

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    page = browser_sign_in(conn, app, "ana")
    %{app: app, ana: ana, page: page, mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(%{page: page, ana: ana, app: app}, mode) do
    page =
      page
      |> click_link("Settings")
      |> assert_live()
      |> click_link("Choose your Alerts")
      |> assert_has("p", text: "Nothing needs your attention.")
      |> screen("alerts-empty", mode)

    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    StandInSimpleFIN.add_account(app.simplefin, bank, name: "Daily", balance: "42")
    connect_simplefin(ana, StandInSimpleFIN.setup_token(app.simplefin))
    StandInSimpleFIN.break_bank(app.simplefin, bank, "Sign in again.")
    TestClock.advance(app.clock, hour: 6)

    wallet = add_account(ana, name: "Wallet", starting_balance: "3000")
    add_transaction(ana, wallet, description: "Sofa", amount: "1250")

    for day <- ~w(2026-03-17 2026-04-17 2026-05-17),
        do: add_transaction(ana, wallet, description: "Water", amount: "50", date: day)

    page
    # It comes by itself.
    |> assert_has("#alerts li[data-kind=connection]", text: "Sign in again.", timeout: 30_000)
    |> click_link("Overview")
    |> assert_has("#alerts-strip", text: "Village Bank")
    |> screen("alerts-overview", mode)
    |> click("#alerts-strip")
    |> assert_has("#alerts li", count: 4)
    |> screen("alerts", mode)
    |> click("#alerts li[data-kind=large] button")
    |> assert_has("#alerts li", count: 3)
    |> uncheck("Bills due")
    |> fill_in("Low is below this amount, in USD", with: "much")
    |> click_button("Save")
    |> assert_has(".error", text: "Write an amount like", exact: false)
    |> screen("alerts-wrong", mode)
    |> fill_in("Low is below this amount, in USD", with: "20")
    |> click_button("Save")
    |> assert_has("#alerts li", count: 1)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx, ctx.mode))
end
