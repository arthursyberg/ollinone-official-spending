defmodule Spending.BrowserYearInReviewTest do
  @moduledoc "Looking back on a year in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ~w(ana Checking Card Acme Rent Trattoria K) ++
         ["Corner Market", "Card bill", "Payment"] ++
         Spending.Money.currencies() ++
         Enum.map(1..12, &Calendar.strftime(Date.new!(2026, &1, 1), "%b"))

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    [checking, card] = for name <- ["Checking", "Card"], do: add_account(ana, name: name)

    for {account, name, amount, date, fields} <- [
          {checking, "Acme", "2650", "2025-03-01",
           [category: "Income › Paycheck", direction: "credit"]},
          {checking, "Rent", "1500", "2025-04-01", [category: "Housing › Rent or mortgage"]},
          {card, "Trattoria", "186.40", "2025-06-04", [category: "Eating out"]},
          {checking, "Acme", "2650", "2026-05-01",
           [category: "Income › Paycheck", direction: "credit"]},
          {checking, "Rent", "1650", "2026-06-01", [category: "Housing › Rent or mortgage"]},
          {card, "Trattoria", "86.40", "2026-06-04", [category: "Eating out"]},
          {card, "Corner Market", "312.25", "2026-05-09", [category: "Groceries"]},
          {checking, "Card bill", "300", "2026-06-11", []},
          {card, "Payment", "300", "2026-06-11", [direction: "credit"]}
        ],
        do:
          add_transaction(
            ana,
            account,
            [description: name, amount: amount, date: date] ++ fields
          )

    %{page: browser_sign_in(conn, app, "ana"), mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp walk(page, mode) do
    page
    |> click_link("header nav a", "Reports")
    |> click_link("Year in review")
    |> assert_has(".highlights > div", count: 4)
    |> evaluate("document.documentElement.scrollWidth <= innerWidth", &assert/1)
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("year-in-review-#{mode}.png")
    |> click_link("Year before")
    |> assert_has("#days", text: "Jan 1, 2025 to Dec 31, 2025")
    |> assert_has(".nothing-before")
    |> click(".highlights a >> nth=0")
    |> assert_has("#sum", text: "$1,686.40")
  end

  test("a year is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
