defmodule Spending.BrowserCategoriesTest do
  @moduledoc "Categories in a real browser, from adding one to deleting it."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Cash wallet", "Sailing", "Rope", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    account = add_account(ana, name: "Cash wallet")
    add_transaction(ana, account, description: "Rope", amount: "12", category: "Groceries")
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
    |> assert_has("#categories .category", text: "Coffee")
    |> assert_live()
    |> click_button("Hide Pets")
    |> assert_has("#hidden .category", text: "Pets")
    |> screen("categories", mode)
    |> click_link("Add a Category")
    |> assert_live()
    |> click_button("Add")
    |> assert_has(".error", text: "Choose an icon")
    |> fill_in("Name", with: "Sailing")
    |> choose("Purple")
    |> choose("Flag")
    |> screen("category-form", mode)
    |> click_button("Add")
    |> assert_has("#categories .category", text: "Sailing")
    |> assert_live()
    |> click_link("header nav a", "Transactions")
    |> assert_has("#transactions .category", text: "Groceries")
    |> screen("transactions-categories", mode)
    |> click_link("Rope")
    |> assert_live()
    |> select("Category", option: "Sailing")
    |> screen("transaction-form-category", mode)
    |> click_button("Save")
    |> assert_has("#transactions .category", text: "Sailing")
    |> click_link("header nav a", "Transactions")
    |> click_link(".within a", "Categories")
    |> assert_live()
    |> click_link("Change Sailing")
    |> assert_live()
    |> click_link("Delete")
    |> assert_live()
    |> screen("category-delete", mode)
    |> select("Where its Transactions go", option: "Travel")
    |> click_button("Delete")
    |> assert_has("#categories")
    |> refute_has("#categories .category", text: "Sailing")
    |> click_link("header nav a", "Transactions")
    |> assert_has("#transactions .category", text: "Travel")
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
