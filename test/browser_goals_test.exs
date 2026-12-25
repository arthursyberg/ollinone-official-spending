defmodule Spending.BrowserGoalsTest do
  @moduledoc "Goals in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Rainy day", "Kitchen", "Japan", "Savings", "Jar", "Euros", "EUR", "USD", "Visa"]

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

  defp add(page, name, amount, date, accounts) do
    page
    |> click_link("Add a Goal")
    |> assert_live()
    |> fill_in("What you save for", with: name)
    |> fill_in("How much you want to have", with: amount)
    |> fill_in("By when, if there is a date", with: date)
    |> then(&Enum.reduce(accounts, &1, fn a, page -> check(page, a, exact: false) end))
    |> click_button("Add")
    |> assert_has("#goals h3", text: name)
    |> assert_live()
  end

  defp walk(%{page: page, ana: ana, app: app}, mode) do
    page =
      page
      |> click_link("Goals")
      |> assert_has("p", text: "You have no Goals yet.")
      |> screen("goals-empty", mode)
      |> click_link("Add a Goal")
      |> assert_has("p", text: "Add an Account first", exact: false)
      |> screen("goal-without-account", mode)

    savings = add_account(ana, name: "Savings", starting_balance: "6200")
    TestClock.advance(app.clock, minute: 1)
    add_account(ana, name: "Jar", starting_balance: "145.50")
    add_account(ana, name: "Euros", currency: "EUR", starting_balance: "700")

    add_transaction(ana, savings,
      amount: "300",
      direction: "credit",
      date: "2026-06-12",
      description: "Set aside"
    )

    page
    |> click_link("Goals")
    |> add("Rainy day", "5000", "", ["Savings"])
    |> add("Kitchen", "12000", "2027-03-01", ["Savings", "Jar"])
    |> click_link("Add a Goal")
    |> assert_live()
    |> click_button("Add")
    |> assert_has(".error", text: "Choose at least one Account")
    |> screen("goal-form", mode)
    |> click_link("Cancel")
    |> assert_has("#goals")
    |> assert_live()
    |> click_link("Add a Goal")
    |> assert_live()
    |> select("Currency", option: "EUR")
    |> assert_has(".choices label", text: "Euros")
    |> fill_in("What you save for", with: "Japan")
    |> fill_in("How much you want to have", with: "2500")
    |> fill_in("By when, if there is a date", with: "2026-10-20")
    |> check("Euros", exact: false)
    |> click_button("Add")
    |> assert_has("#goals h3", text: "Japan")
    |> assert_has("#month")
    |> screen("goals", mode)
    |> click_link("Change Kitchen")
    |> assert_has("button", text: "Delete")
    |> screen("goal", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx, ctx.mode))
end
