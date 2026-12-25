defmodule Spending.BrowserForecastTest do
  @moduledoc "The forecast and trying a one-off cost in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "House", "Card", "0K", "5K", "USD"] ++
         Enum.map(1..12, &Calendar.strftime(Date.new!(2026, &1, 1), "%b"))

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    house = add_account(ana, name: "House", starting_balance: "900")
    card = add_account(ana, name: "Card", starting_balance: "-240")

    (card <> "/edit")
    |> then(&SpendingWeb.PendingCase.open(ana, &1))
    |> Phoenix.LiveViewTest.form("form", account: %{chosen_kind: "card"})
    |> Phoenix.LiveViewTest.render_submit()

    for {name, amount, day, way} <- [
          {"Pay", "2400", "01", "credit"},
          {"Rent", "1450", "05", "debit"},
          {"Groceries and such", "700", "12", "debit"}
        ],
        month <- ~w(03 04 05 06) do
      # Not the same each time, or it would repeat
      name = if way == "debit" and day == "12", do: name <> " #{month}", else: name

      add_transaction(ana, house,
        description: name,
        amount: amount,
        date: "2026-#{month}-#{day}",
        direction: way
      )
    end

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
    |> click_link("header nav a", "Net Worth")
    |> assert_live()
    |> click_link("See the forecast")
    |> assert_live()
    |> click("nav a[href='/bills']")
    |> assert_live()
    |> screenshot("forecast-from-bills-#{mode}.png")
    |> click_link("See the forecast")
    |> assert_live()
    |> click("#forecasts a:has-text('House')")
    |> assert_has("#forecast h2", text: "House in the next 12 months")
    |> screen("forecast", mode)
    |> drag("#forecast h2", to: ".chart .target >> nth=14")
    |> screenshot("forecast-hover-#{mode}.png")
    |> click_button("Try it")
    |> assert_has(".error", text: "Fill this in", count: 2)
    |> screen("forecast-wrong", mode)
    |> fill_in("Amount", with: "5500", exact: true)
    |> fill_in("When", with: "2026-11-20")
    |> select("Account", option: "House (USD)", exact: true)
    |> click_button("Try it")
    |> assert_has(".tried", text: "With a cost of $5,500.00 on Nov 20, 2026")
    |> assert_has("#forecast .missed", text: "It may go below zero around", exact: false)
    |> screen("forecast-tried", mode)
    |> click("summary")
    |> assert_has(".chart th", text: "Without it")
    |> screen("forecast-table", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
