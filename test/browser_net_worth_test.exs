defmodule Spending.BrowserNetWorthTest do
  @moduledoc "Net Worth over time, Possessions, holdings and a loan's end in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Brokerage", "Mortgage", "Home", "Total Market", "VTI", "Bonds"] ++
         ["BND", "0K"] ++
         Spending.Money.currencies() ++
         Enum.map(1..12, &Calendar.strftime(Date.new!(2026, &1, 1), "%b"))

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")

    holdings = [
      %{
        id: "1",
        symbol: "VTI",
        description: "Total Market",
        shares: "10.5",
        market_value: "3100"
      },
      %{id: "2", symbol: "VTI", description: "Total Market", shares: "1", market_value: "290"},
      %{id: "3", symbol: "BND", description: "Bonds", shares: "", market_value: "1610.25"}
    ]

    for fields <- [
          [name: "Brokerage", balance: "5000.25", holdings: holdings],
          [name: "Mortgage", balance: "-210000"]
        ],
        do: StandInSimpleFIN.add_account(app.simplefin, bank, fields)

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

  defp worth(page, amount, date) do
    page
    |> fill_in("What it is worth now", with: amount, exact: false)
    |> fill_in("Since", with: date)
    |> click_button("Update")
    |> assert_has("#values li", text: amount)
    |> assert_live()
  end

  # A drag is the only way here to leave the mouse somewhere.
  defp point_at_chart(page) do
    page
    |> drag(".net-worth .sides", to: ".chart .target >> nth=14")
    |> evaluate(
      "[...document.querySelectorAll('.tip')].filter(tip => getComputedStyle(tip).visibility == 'visible').length",
      &assert(&1 == 1)
    )
  end

  defp walk(page, mode) do
    page
    |> click_link("header nav a", "Net Worth")
    |> assert_has("p", text: "Its history starts today.", exact: false)
    |> screen("net-worth-first-day", mode)
    |> click_link("Add a Possession")
    |> assert_live()
    |> fill_in("Name, such as Home", with: "Home")
    |> fill_in("What it is worth", with: "250,000")
    |> fill_in("Since", with: "2025-11-20")
    |> screen("possession-form", mode)
    |> click_button("Add")
    |> assert_has("#possessions", text: "Home")
    |> assert_live()
    |> click("#possessions a")
    |> assert_live()
    |> worth("262,000", "2026-01-15")
    |> worth("259,500", "2026-03-02")
    |> worth("281,000", "2026-05-20")
    |> screen("possession", mode)
    |> click_link("header nav a", "Net Worth")
    |> assert_has(".net-worth", text: "$76,000.25")
    |> assert_has(".chart text", text: "$300K")
    |> assert_has(".chart text", text: "$0", exact: true)
    |> screen("net-worth", mode)
    |> point_at_chart()
    |> screenshot("net-worth-hover-#{mode}.png")
    |> click("summary")
    |> assert_has(".chart tbody tr", text: "$76,000.25")
    |> screen("net-worth-table", mode)
    |> click("#accounts a:has-text('Brokerage')")
    |> assert_has("#holdings", text: "11.5")
    |> screen("holdings", mode)
    |> click_link("header nav a", "Net Worth")
    |> assert_live()
    |> click("#accounts a:has-text('Mortgage')")
    |> assert_live()
    |> click_link("Change")
    |> assert_live()
    |> fill_in("Interest rate, in percent a year", with: "5.25")
    |> fill_in("What you pay each month", with: "1450", exact: false)
    |> screen("loan-form", mode)
    |> click_button("Save")
    |> assert_has("#payoff", text: "Paid off around")
    |> screen("loan", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
