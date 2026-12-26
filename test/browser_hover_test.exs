defmodule Spending.BrowserHoverTest do
  @moduledoc "Every picture and tooltip works with touch alone and with the keyboard alone."
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.RecurringCase, only: [repeat: 5]

  setup %{conn: conn} do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-12-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    checking = add_account(ana, name: "Checking", starting_balance: "2400")

    repeat(
      %{conn: ana, account: checking},
      "Rent",
      ["1650"],
      ~w(2026-10-01 2026-11-01 2026-12-01),
      "debit"
    )

    add_transaction(ana, checking,
      description: "Corner Market",
      amount: "94.00",
      date: "2026-12-05",
      category: "Groceries"
    )

    add_transaction(ana, checking,
      description: "Acme",
      amount: "2650",
      date: "2026-12-01",
      direction: "credit",
      category: "Income › Paycheck"
    )

    %{app: app, ana: ana, page: browser_sign_in(conn, app, "ana")}
  end

  @tag :touch
  test "month circle days and bills can be read with touch alone before opening", %{page: page} do
    page =
      page
      |> assert_has(".month-circle")
      |> click(".month-circle .day >> nth=4")
      # Still on Overview, and the day's spending is readable without leaving the page.
      |> assert_has(".month-circle")
      |> assert_has(".month-circle .picture-tip", text: "$94.00")

    # Tapping the same day again opens the Transactions behind it.
    page
    |> click(".month-circle .day >> nth=4")
    |> assert_has("#sum", text: "$94.00")
  end

  @tag :touch
  test "month circle bills can be read with touch alone before opening", %{page: page} do
    page =
      page
      |> click(".month-circle .bill >> nth=0")
      |> assert_has(".month-circle")
      |> assert_has(".month-circle .picture-tip", text: "Rent")

    page
    |> click(".month-circle .bill >> nth=0")
    |> assert_has("#one", text: "Rent")
  end

  test "month circle days can be read and opened with keyboard alone", %{page: page} do
    page
    |> evaluate("document.querySelector('.month-circle .day').focus(), true")
    |> assert_has(".month-circle .picture-tip", text: "$0.00")
    |> press(".month-circle .day >> nth=0", "ArrowRight")
    |> press(".month-circle .day >> nth=1", "ArrowRight")
    |> press(".month-circle .day >> nth=2", "ArrowRight")
    |> press(".month-circle .day >> nth=3", "ArrowRight")
    |> assert_has(".month-circle .picture-tip", text: "$94.00")
    |> press(".month-circle .day >> nth=4", "Enter")
    |> assert_has("#sum", text: "$94.00")
  end

  @tag :touch
  test "line chart tooltips can be read with touch alone", %{page: page} do
    page
    |> click_link("Forecast")
    |> assert_has("#forecast-chart")
    |> click("#forecast-chart .place .target >> nth=2")
    |> assert_has("#forecast-chart .place.active .tip")
    |> assert_has("#forecast-chart .picture-tip")
  end

  test "line chart tooltips can be read with keyboard alone", %{page: page} do
    page
    |> click_link("Forecast")
    |> assert_has("#forecast-chart")
    |> evaluate("document.querySelector('#forecast-chart .place').focus(), true")
    |> assert_has("#forecast-chart .place.active .tip")
    |> press("#forecast-chart .place >> nth=0", "ArrowRight")
    |> assert_has("#forecast-chart .place.active .tip")
    |> assert_has("#forecast-chart .picture-tip")
  end

  @tag :touch
  test "reports month bars and money flow can be read with touch alone before opening", %{
    page: page
  } do
    page =
      page
      |> click_link("Reports")
      |> assert_has(".by-month .chart")
      |> click(".by-month .chart .place .target >> nth=0")
      |> assert_has(".by-month .chart .place.active .tip")
      |> assert_has(".by-month .chart .picture-tip")

    page =
      page
      |> click(".flow .place >> nth=0")
      |> assert_has(".flow .picture-tip")

    page
    |> click(".flow .place >> nth=0")
    |> assert_has("#sum")
  end

  @tag :touch
  test "category bubbles can be read with touch alone before opening", %{page: page} do
    page =
      page
      |> assert_has("#bubbles")
      |> click("#bubbles a >> nth=0")
      |> assert_has("#bubbles")
      |> assert_has(".bubbles-box .picture-tip", text: "$")

    page
    |> click("#bubbles a >> nth=0")
    |> assert_has("#sum")
  end

  test "category bubbles can be read and opened with keyboard alone", %{page: page} do
    page
    |> assert_has("#bubbles")
    |> evaluate("document.querySelector('#bubbles a').focus(), true")
    |> assert_has(".bubbles-box .picture-tip", text: "$")
    |> press("#bubbles a >> nth=0", "Enter")
    |> assert_has("#sum")
  end
end
