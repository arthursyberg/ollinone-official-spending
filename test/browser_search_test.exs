defmodule Spending.BrowserSearchTest do
  @moduledoc "Searching, saving a filter and opening it again in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Checking", "Euros", "Corner Bakery", "Violin", "Rent", "holiday", "Bread", "EUR"] ++
         ["USD", "Jun", "Eating out", "Groceries"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    checking = add_account(ana, name: "Checking")
    euros = add_account(ana, name: "Euros", currency: "EUR")

    for {account, name, amount, day} <- [
          {checking, "Corner Bakery", "12.50", 1},
          {checking, "Rent", "900", 2},
          {euros, "Violin", "80", 3}
        ],
        do:
          add_transaction(ana, account,
            description: name,
            amount: amount,
            date: "2026-06-0#{day}"
          )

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
    |> assert_has("#transactions li", count: 3)
    |> screen("search", mode)
    # As it is typed, and the field keeps the focus
    |> click("#search_text")
    |> type("#search_text", "bak")
    |> assert_has("#transactions li", count: 1)
    |> assert_has("#search_text:focus")
    |> screen("search-found", mode)
    |> click_button("More filters")
    |> assert_has("#search_from")
    |> fill_in("Highest amount", with: "lots")
    |> assert_has(".error", text: "Write an amount like")
    |> screen("search-wrong", mode)
    |> fill_in("Highest amount", with: "20")
    |> assert_has(".error", count: 0)
    |> fill_in("Name to save this filter by", with: "Bread")
    |> click_button("Save")
    |> assert_has("#filters a[aria-current]", text: "Bread")
    |> screen("search-saved", mode)
    |> click_link("Show all Transactions")
    |> assert_has("#transactions li", count: 3)
    |> click_link("Bread")
    |> assert_has("#transactions li", count: 1)
    |> assert_has("#search_most[value='20']")
    |> assert_has("#search_text[value='bak']")
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
