defmodule Spending.BrowserRulesTest do
  @moduledoc "Making a Rule, looking at what it changes, and ordering Rules in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Checking", "Zorblax", "The Z", "odd", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, name: "Checking", balance: "1000")

    for {amount, on} <- [{"-80", ~D[2026-06-10]}, {"-30", ~D[2026-06-11]}] do
      fields = [description: "Zorblax", amount: amount, on: on]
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
    |> click_link(".within a", "Categories")
    |> assert_live()
    |> click_link("Your Rules")
    |> assert_has("p", text: "no Rules yet")
    |> assert_live()
    |> click_link("Add a Rule")
    |> assert_has("#rule")
    |> assert_live()
    |> click_button("Show what it changes")
    |> assert_has(".error", text: "Fill in at least one")
    |> screen("rule-wrong", mode)
    |> fill_in("Merchant, as it was called before anyone renamed it", with: "zorblax")
    |> select("Category", option: "Gifts")
    |> fill_in("Tags, with commas between", with: "odd")
    |> fill_in("New name", with: "The Z")
    |> click_button("Split off a part")
    |> assert_has(".split", count: 1)
    |> select("Category of part 1", option: "Fun")
    |> fill_in("Percent of part 1", with: "25")
    |> click_button("Show what it changes")
    |> assert_has("#preview li", count: 2)
    |> screen("rule-preview", mode)
    |> click_button("Save, only for new Transactions")
    |> assert_has("#rules li", count: 1)
    |> assert_live()
    |> click_link("Add a Rule")
    |> assert_has("#rule")
    |> assert_live()
    |> fill_in("Lowest amount", with: "50")
    |> select("Which way the money went", option: "Out")
    |> select("Category", option: "Groceries")
    |> click_button("Show what it changes")
    |> click_button("Save, only for new Transactions")
    |> assert_has("#rules li", count: 2)
    |> assert_live()
    |> click_button("Move Rule 2 up")
    |> assert_has("#rules li:first-child", text: "Groceries")
    |> screen("rules", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
