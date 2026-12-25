defmodule Spending.BrowserReconnectTest do
  @moduledoc "Disconnecting, an Account that may be an earlier one, and deleting one, in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Zorblax Checking", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")

    account =
      StandInSimpleFIN.add_account(app.simplefin, bank, name: "Zorblax Checking", balance: "1000")

    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    connect_simplefin(ana, StandInSimpleFIN.setup_token(app.simplefin))
    page = browser_sign_in(conn, app, "ana")

    again = fn ->
      TestClock.advance(app.clock, minute: 1)
      StandInSimpleFIN.renew_ids(app.simplefin, account)
      connect_simplefin(ana, StandInSimpleFIN.setup_token(app.simplefin))
    end

    %{page: page, again: again, mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(%{page: page, mode: mode, again: again}) do
    page =
      page
      |> click("header nav a[href='/transactions']")
      |> click("#accounts a")
      |> click("a[href='/connections']")
      |> assert_has(".connection")
      |> screen("connections", mode)
      |> click(".connection a.delete")
      |> assert_has("button", text: "Disconnect")
      |> screen("disconnect", mode)
      |> click_button("Disconnect")
      |> assert_has("h2", text: "Connect your banks")
      |> click("header nav a[href='/transactions']")
      |> assert_has("#accounts a", count: 1)
      |> click("#accounts a")
      |> assert_has("p", text: "SimpleFIN is disconnected")
      |> screen("account-disconnected", mode)

    again.()

    page
    |> click_link("header nav a", "Transactions")
    |> click_link(".within a", "To Review")
    |> assert_has("#accounts a", count: 1)
    |> click("#accounts a")
    |> assert_has(".review", text: "you had here before")
    |> screen("account-same", mode)
    |> click("#same li button")
    |> refute_has("#same")
    |> assert_has("p", text: "Updated")
    |> assert_live()
    |> click_link("Change")
    |> assert_has(".delete")
    |> screen("account-change", mode)
    |> click("a.delete")
    |> assert_has("button", text: "Delete")
    |> screen("account-delete", mode)
    |> click_button("Delete")
    |> assert_has("h1", text: "Transactions")
    |> refute_has("#accounts a")
  end

  test("every screen is in the look, accessible and ready for translation", ctx, do: walk(ctx))

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx))
end
