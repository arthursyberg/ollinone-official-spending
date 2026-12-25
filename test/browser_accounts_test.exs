defmodule Spending.BrowserAccountsTest do
  @moduledoc "Manual Accounts in a real browser, from adding one to deleting what is in it."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Cash wallet", "Corner Market", "Birthday", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    # The browser's own time zone may be on another day than UTC.
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{page: browser_sign_in(conn, app, "ana"), mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own ++ Spending.Money.currencies())
    |> screenshot("#{name}-#{mode}.png")
  end

  defp add(page, description, amount, way) do
    page
    |> click_link("Add a Transaction")
    |> assert_live()
    |> fill_in("What it was", with: description)
    |> choose(way)
    |> fill_in("Amount in USD", with: amount)
    |> click_button("Save")
    |> assert_has("#transactions a", text: description)
    |> assert_live()
  end

  defp walk(page, mode) do
    page
    |> click_link("Add an Account")
    |> assert_live()
    |> fill_in("Name", with: "Cash wallet")
    |> fill_in("What is in it now", with: "lots", exact: false)
    |> click_button("Add")
    |> assert_has(".error", text: "Write an amount like 1234.50")
    |> screen("account-form", mode)
    |> fill_in("What is in it now", with: "85", exact: false)
    |> click_button("Add")
    |> assert_has("#balance", text: "$85.00")
    |> add("Corner Market", "30.25", "Out")
    |> add("Birthday", "20", "In")
    |> assert_has("#balance", text: "$74.75")
    |> screen("account", mode)
    |> click_link("header nav a", "Transactions")
    |> assert_has("h2", text: "All Transactions")
    |> screen("transactions", mode)
    |> click_link("Corner Market")
    |> assert_has("button", text: "Delete")
    |> screen("transaction-form", mode)
    |> with_dialog(fn %{message: "Delete this" <> _} -> :accept end, &click_button(&1, "Delete"))
    |> assert_has("#balance", text: "$105.00")
    |> click_link("Overview")
    |> assert_has("#accounts a", text: "$105.00")
    |> screen("overview-accounts", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
