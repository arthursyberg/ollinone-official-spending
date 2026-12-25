defmodule Spending.BrowserOverviewTest do
  @moduledoc "The Overview in a real browser, with a month like the one in `docs/look/`."
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 3]
  import SpendingWeb.RecurringCase, only: [repeat: 5]

  @own ["ana", "Internet", "Phone", "Streaming", "Rent", "City Power", "Paycheck", "Home"] ++
         ["Everyday Checking", "Rainy Day Savings", "Cash wallet", "Euros", "EUR", "USD"] ++
         ["Corner Market", "Toy Shop", "Noodle Bar", "Garage", "Savings", "Dec", "Jan", "Nov"]

  # What was spent on everyday things on each day of the month
  @days [
    {2, 94, "Groceries"},
    {3, 38, "Eating out"},
    {5, 212, "Gifts"},
    {6, 129, "Groceries"},
    {7, 42, "Car"},
    {9, 68, "Eating out"},
    {11, 158, "Car"},
    {12, 84, "Groceries"},
    {13, 236, "Gifts"},
    {15, 61, "Eating out"},
    {17, 48, "Groceries"},
    {18, 960, "Car"},
    {19, 110, "Groceries"},
    {21, 56, "Eating out"},
    {23, 64.50, "Gifts"},
    {24, 86.14, "Groceries"}
  ]
  @shops %{
    "Groceries" => "Corner Market",
    "Gifts" => "Toy Shop",
    "Eating out" => "Noodle Bar",
    "Car" => "Garage"
  }

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-12-24 12:00:00.000000Z])
    page = browser_sign_in(conn, app, "ana")
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    %{app: app, ana: ana, page: page, mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp household(%{ana: ana, app: app}) do
    accounts =
      for {name, balance, currency} <- [
            {"Everyday Checking", "2400", "USD"},
            {"Rainy Day Savings", "12640", "USD"},
            {"Cash wallet", "85", "USD"},
            {"Euros", "300", "EUR"}
          ] do
        TestClock.advance(app.clock, second: 1)
        add_account(ana, name: name, starting_balance: balance, currency: currency)
      end

    checking = hd(accounts)
    ctx = %{conn: ana, account: checking}
    repeat(ctx, "Paycheck", ["4800"], ~w(2026-10-01 2026-11-01 2026-12-01), "credit")

    for {name, amount, days, category} <- [
          {"Rent", "1650", ~w(2026-10-01 2026-11-01 2026-12-01), "Housing"},
          {"City Power", "118.20", ~w(2026-10-22 2026-11-22 2026-12-22), "Utilities"},
          {"Internet", "65", ~w(2026-09-27 2026-10-27 2026-11-27), "Utilities › Internet"},
          {"Phone", "48", ~w(2026-09-28 2026-10-28 2026-11-28), "Utilities › Phone"},
          {"Streaming", "18", ~w(2026-08-31 2026-09-30 2026-10-31 2026-11-30), "Fun › Streaming"}
        ],
        day <- days do
      add_transaction(ana, checking,
        description: name,
        amount: amount,
        date: day,
        category: category
      )
    end

    for {day, amount, category} <- @days do
      add_transaction(ana, checking,
        description: @shops[category],
        amount: amount,
        date: Date.new!(2026, 12, day),
        category: category
      )
    end

    limits = %{"Groceries" => "700", "Car" => "1450", "Eating out" => "300", "Gifts" => "400"}
    add_budget(ana, [checking], limits)
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> whole(name <> "-#{mode}.png")
  end

  # The whole page, as in docs/look
  defp whole(page, name) do
    PhoenixTest.Playwright.screenshot(page, name, full_page: true)
  end

  defp walk(%{page: page, app: app, mode: mode} = ctx) do
    page = screen(page, "overview-new", mode)
    household(ctx)

    page
    |> visit(app.url <> "/")
    |> assert_has("#left", text: "Left to spend")
    |> screen("overview-full", mode)
    |> click("#left")
    |> assert_has("#left-sum", text: "Bills still expected")
    |> click("summary")
    |> assert_has("[data-day='2026-12-18']", text: "Garage", count: 0)
    |> screen("overview-sum", mode)
    |> click("#left")
    |> click("summary")
    |> click_button("Arrange")
    |> assert_has("#sections li", count: 8)
    |> drag("#section-accounts", to: "#section-month")
    |> assert_has("[role=status]", text: "Accounts is number 1 of 8.")
    # The same with the keyboard, which stays on the button
    |> press("#down-accounts", "Enter")
    |> assert_has("[role=status]", text: "Accounts is number 2 of 8.")
    |> assert_has("#down-accounts:focus")
    |> press("#down-accounts", "Space")
    |> assert_has("[role=status]", text: "Accounts is number 3 of 8.")
    |> assert_has("#down-accounts:focus")
    |> press("#show-latest", "Enter")
    |> assert_has("[role=status]", text: "Latest is hidden.")
    |> screen("overview-arranged", mode)
    |> click_button("Put everything back")
    |> click_link("Month before")
    |> assert_has("#left", text: "This month has ended")
    |> screen("overview-ended", mode)
    |> click_link("#currencies a", "EUR")
    |> assert_has("#where", text: "Nothing was spent in this month.")
    |> screen("overview-euros", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx, do: walk(ctx))

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx))
end
