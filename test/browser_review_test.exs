defmodule Spending.BrowserReviewTest do
  @moduledoc "To Review in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Zorblax", "Market", "Starbucks", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, name: "Zorblax", balance: "1000")

    for {description, on} <- [
          {"Zorblax", ~D[2026-06-14]},
          {"Market", ~D[2026-06-13]},
          {"Starbucks", ~D[2026-06-12]}
        ] do
      fields = [description: description, amount: "-4.50", on: on]
      StandInSimpleFIN.add_transaction(app.simplefin, account, fields)
    end

    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    connect_simplefin(ana, StandInSimpleFIN.setup_token(app.simplefin))
    %{page: browser_sign_in(conn, app, "ana"), mode: if(ctx[:dark], do: "dark", else: "light")}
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
    |> assert_has("#transactions li", count: 2)
    |> assert_live()
    |> check("Select Market")
    |> assert_has(".bulk legend", text: "Change 1 Transaction")
    |> screen("review", mode)
    |> click_button("Their Categories are right")
    |> assert_has("[role=status]", text: "1 Category kept.")
    |> click("#transactions li:first-child a")
    |> assert_has(".review", text: "isn't sure")
    |> screen("review-transaction", mode)
    |> select("Category", option: "Travel")
    |> click_button("Save")
    |> assert_has("#transactions .category", text: "Travel")
    |> click_link("header nav a", "Transactions")
    |> click_link(".within a", "To Review")
    |> assert_has(".transactions", text: "There is nothing to review.")
    |> screen("review-done", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
