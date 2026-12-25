defmodule Spending.BrowserSplitsTest do
  @moduledoc "Splitting a Transaction and correcting a refund in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Checking", "Zorblax", "Quiet Books", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, name: "Checking", balance: "1000")

    for {description, amount, on} <- [
          {"Zorblax", "-80", ~D[2026-06-10]},
          {"Quiet Books", "-30", ~D[2026-06-11]},
          {"Zorblax", "25", ~D[2026-06-14]}
        ] do
      fields = [description: description, amount: amount, on: on]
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
    |> assert_live()
    |> click("#transactions li:last-child a")
    |> assert_has("#cost", text: "$55.00")
    |> assert_live()
    |> select("Category", option: "Groceries")
    |> click_button("Split it")
    |> assert_has(".split", count: 1)
    |> refute_has(".error")
    |> select("Category of part 1", option: "Shopping › Clothes")
    |> fill_in("Amount of part 1", with: "20")
    |> click_button("Split off another part")
    |> assert_has(".split", count: 2)
    |> select("Category of part 2", option: "Gifts")
    |> fill_in("Amount of part 2", with: "90")
    |> assert_has(".error", text: "come to more than the whole")
    |> screen("split-too-much", mode)
    |> click_button("Take away part 1")
    |> assert_has(".split", count: 1)
    |> fill_in("Amount of part 1", with: "10.50")
    |> assert_has(".left", text: "$69.50")
    |> screen("split", mode)
    |> click_button("Save")
    |> assert_has(".part", text: "$10.50")
    |> screen("split-list", mode)
    |> click("#transactions li:first-child a")
    |> assert_has("#purchase", text: "Zorblax")
    |> assert_live()
    |> fill_in("Find the purchase, by name or amount", with: "quiet")
    |> assert_has("#purchases li", count: 1)
    |> screen("refund", mode)
    |> click_button("It pays this back")
    |> assert_has("#purchase", text: "Quiet Books")
    |> screen("refund-corrected", mode)
    |> click("#purchase a")
    |> assert_has("#cost", text: "$5.00")
    |> screen("refunded", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
