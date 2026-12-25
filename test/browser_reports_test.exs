defmodule Spending.BrowserReportsTest do
  @moduledoc "Building a report, looking at its charts and taking it along in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ~w(ana Checking Card Acme Trattoria Zzyzx K) ++
         ["Blue Cup", "Corner Market", "Card bill", "Payment", "Gas & Go", "Summer", "Bookshop"] ++
         Spending.Money.currencies() ++
         Enum.map(1..12, &Calendar.strftime(Date.new!(2026, &1, 1), "%b"))

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    [checking, card] = for name <- ["Checking", "Card"], do: add_account(ana, name: name)
    pay = [category: "Income › Paycheck", direction: "credit"]

    for {account, name, amount, date, fields} <- [
          {checking, "Acme", "2650", "2026-04-01", pay},
          {checking, "Acme", "2650", "2026-05-01", pay},
          {checking, "Acme", "2650", "2026-06-01", pay},
          {checking, "Rent", "1650", "2026-05-01", category: "Housing › Rent or mortgage"},
          {checking, "Rent", "1650", "2026-06-01", category: "Housing › Rent or mortgage"},
          {card, "Trattoria", "86.40", "2026-06-04", category: "Eating out"},
          {card, "Blue Cup", "41.50", "2026-05-03", category: "Eating out › Coffee"},
          {card, "Corner Market", "312.25", "2026-05-09", category: "Groceries"},
          {card, "Corner Market", "268.10", "2026-06-09", category: "Groceries"},
          {card, "Gas & Go", "95", "2026-06-10", category: "Car › Fuel"},
          {card, "Bookshop", "23.99", "2026-06-10", category: "Fun › Books"},
          {checking, "Card bill", "300", "2026-06-11", []},
          {card, "Payment", "300", "2026-06-11", direction: "credit"}
        ],
        do:
          add_transaction(
            ana,
            account,
            [description: name, amount: amount, date: date] ++ fields
          )

    %{page: browser_sign_in(conn, app, "ana"), mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(["Rent" | @own])
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(page, mode) do
    page
    |> click_link("Reports")
    |> assert_has(".by-category .bars li", count: 6)
    # Nothing is wider than the window.
    |> evaluate("document.documentElement.scrollWidth <= innerWidth", &assert/1)
    |> screen("reports", mode)
    |> select("Period", option: "This month")
    |> assert_has(".by-month .target", count: 1)
    |> select("Compare with", option: "The period before it")
    |> assert_has(".by-month .sums.before")
    |> click("#report_category summary")
    |> check("Groceries")
    |> assert_has(".by-category .bars li", count: 1)
    # The list stays open for the next one.
    |> check("Eating out")
    |> assert_has(".by-category .bars li", count: 2)
    |> assert_has("#report_category summary", text: "2 chosen")
    |> screen("reports-compared", mode)
    |> fill_in("Name to save this report by", with: "Summer")
    |> click_button("Save")
    |> assert_has("#filters a[aria-current]", text: "Summer")
    |> screen("reports-saved", mode)
    |> click(".by-category .bars a >> nth=0")
    |> assert_has("#sum", text: "$268.10")
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
