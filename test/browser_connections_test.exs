defmodule Spending.BrowserConnectionsTest do
  @moduledoc "Connecting SimpleFIN in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own [
    "ana",
    "Village Bank",
    "Checking",
    "Corner Market",
    "You must reauthenticate.",
    "Jun",
    "Apr"
  ]

  defp screen(page, name, mode) do
    page
    |> assert_accessible()
    |> assert_translated(@own ++ Spending.TimeZone.choices())
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(%{conn: conn} = ctx) do
    mode = if ctx[:dark], do: "dark", else: "light"
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, balance: "1000")
    fields = [description: "Corner Market", amount: "-30.25"]
    StandInSimpleFIN.add_transaction(app.simplefin, account, fields)
    broken = StandInSimpleFIN.add_bank(app.simplefin, "City Bank")
    StandInSimpleFIN.break_bank(app.simplefin, broken)
    StandInSimpleFIN.hold(app.simplefin)

    page =
      conn
      |> browser_sign_in(app, "ana")
      |> click_link("Connect SimpleFIN")
      |> assert_has("h2", text: "Connect your banks")
      |> assert_live()
      |> fill_in("Setup token", with: "nonsense")
      |> click_button("Connect")
      |> assert_has(".error", text: "This isn't a SimpleFIN setup token")
      |> screen("connect", mode)
      |> fill_in("Setup token", with: StandInSimpleFIN.setup_token(app.simplefin))
      |> click_button("Connect")
      |> assert_has("[role=status]", text: "Bringing in your Accounts")

    StandInSimpleFIN.release(app.simplefin, 2)

    page =
      page
      |> assert_has("[role=status]", text: "so far")
      |> assert_has("progress")
      |> screen("connecting", mode)

    StandInSimpleFIN.release(app.simplefin)

    page
    |> assert_has("[role=status]", text: "All your history is in")
    |> screen("connected", mode)
    |> click_link("See your Accounts")
    |> click_link("Corner Market")
    |> assert_has("p", text: "This is what your bank says")
    |> screen("bank-transaction", mode)
    |> click_link("Back")
    |> assert_has("#balance", text: "$969.75")
    |> assert_has("p", text: "Updated Jun 15, 2026 at 12:00 PM")
    |> screen("bank-account", mode)
    |> click_link("Settings")
    |> assert_live()
    |> select("Time zone", option: "Asia/Tokyo")
    |> click_button("Save")
    |> assert_has("[role=status]", text: "Saved.")
    |> screen("settings", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx, do: walk(ctx))

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx))
end
