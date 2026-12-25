defmodule Spending.BrowserBudgetsTest do
  @moduledoc "Budgets in a real browser."
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 4, share_budget: 3]

  @own ["ana", "ben", "ben's", "Household", "Everything", "Joint", "Card", "Cash", "USD"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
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

  defp spend(conn, account, amounts, date) do
    for {category, amount} <- amounts,
        do: add_transaction(conn, account, amount: amount, category: category, date: date)
  end

  defp walk(%{page: page, ana: ana, app: app}, mode) do
    page =
      page
      |> click_link("header nav a", "Budgets")
      |> assert_has("p", text: "You have no Budgets yet.")
      |> screen("budgets-empty", mode)

    card = add_account(ana, name: "Card")
    add_account(ana, name: "Cash")
    spend(ana, card, %{"Groceries" => "640", "Eating out › Coffee" => "31.40"}, "2026-05-10")

    ben = SpendingWeb.AppCase.sign_in(app, "ben")
    joint = add_account(ben, name: "Joint")
    spend(ben, joint, %{"Housing" => "900"}, "2026-06-02")
    limits = %{"Housing" => "950", "Utilities" => "120"}
    ben |> add_budget([joint], limits, name: "Household") |> then(&share_budget(ben, &1, "ana"))

    page =
      page
      |> click_link("Add a Budget")
      |> assert_live()
      |> fill_in("What to call it", with: "Everything")
      |> choose("Assign all my money")
      |> assert_has("p", text: "see what is still to assign", exact: false)
      |> check("What is left, or was too much", exact: false)
      |> click_button("Add")
      |> assert_has(".error", text: "Write an amount for at least one Category")
      |> click_button("Fill in what I spent before")
      |> assert_has("input[value='640.00']")
      |> fill_in("Gifts", with: "much")
      |> click_button("Add")
      |> assert_has(".error", text: "Write an amount like", exact: false)
      |> screen("budget-form", mode)
      |> fill_in("Gifts", with: "400")
      |> fill_in("Car", with: "450")
      |> click_button("Add")
      |> assert_has(".limits .name", text: "Groceries")
      |> assert_live()

    june = %{"Groceries" => "612", "Car › Fuel" => "76.35", "Gifts" => "439"}
    spend(ana, card, june, "2026-06-05")

    paid = [
      amount: "5348",
      category: "Income › Paycheck",
      direction: "credit",
      date: "2026-06-01"
    ]

    add_transaction(ana, card, paid)
    TestClock.set(app.clock, ~U[2026-07-03 12:00:00.000000Z])
    spend(ana, card, %{"Groceries" => "300", "Gifts" => "370"}, "2026-07-02")

    page
    |> click_link("header nav a", "Budgets")
    |> assert_has(".limits .over", text: "over", exact: false)
    |> screen("budgets", mode)
    |> click_link("Share Everything")
    |> assert_has("h2", text: "Share Everything")
    |> screen("budget-share", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx, ctx.mode))
end
