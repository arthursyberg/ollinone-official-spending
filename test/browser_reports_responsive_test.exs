defmodule Spending.BrowserReportsResponsiveTest do
  @moduledoc "Forecast, Net Worth, Reports, and Year in review across screen sizes."
  use SpendingWeb.BrowserCase, async: true

  import SpendingWeb.AppCase,
    only: [add_account: 2, add_transaction: 3, sign_in: 2, start_spending: 1]

  setup %{conn: conn} do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = sign_in(app, "ana")
    checking = add_account(ana, name: "Checking", starting_balance: "2500")
    card = add_account(ana, name: "Card", starting_balance: "-340")

    for {account, name, amount, date, fields} <- [
          {checking, "Acme", "2650", "2026-04-01",
           category: "Income › Paycheck", direction: "credit"},
          {checking, "Acme", "2650", "2026-05-01",
           category: "Income › Paycheck", direction: "credit"},
          {checking, "Acme", "2650", "2026-06-01",
           category: "Income › Paycheck", direction: "credit"},
          {checking, "Rent", "1450", "2026-05-05", category: "Housing › Rent or mortgage"},
          {checking, "Rent", "1450", "2026-06-05", category: "Housing › Rent or mortgage"},
          {card, "Corner Market", "268.10", "2026-06-09", category: "Groceries"},
          {card, "Trattoria", "86.40", "2026-06-04", category: "Eating out"}
        ],
        do:
          add_transaction(ana, account, [description: name, amount: amount, date: date] ++ fields)

    # Give Net Worth two days of history so Chart.line renders there.
    TestClock.advance(app.clock, day: 1)

    %{app: app, ana: ana, page: browser_sign_in(conn, app, "ana")}
  end

  defp assert_charts_readable_and_tables_fit(page) do
    page
    |> evaluate(
      """
      (() => {
        const wrong = []
        for (const details of document.querySelectorAll(".chart details:not([open])")) {
          details.open = true
        }
        for (const figure of document.querySelectorAll("figure.chart")) {
          const panel = figure.closest(".panel")
          const panelBox = panel.getBoundingClientRect()
          const svg = figure.querySelector("svg")
          if (svg) {
            const svgBox = svg.getBoundingClientRect()
            const vb = svg.viewBox.baseVal
            const scale = vb && vb.width ? svgBox.width / vb.width : 1
            for (const text of svg.querySelectorAll("text")) {
              const size = parseFloat(getComputedStyle(text).fontSize) * scale
              if (size < 10) {
                wrong.push(`${figure.id}: text "${text.textContent.trim()}" is ${size.toFixed(1)}px`)
                break
              }
            }
            const frame = svg.parentElement
            const frameBox = frame.getBoundingClientRect()
            if (frameBox.left < panelBox.left - 1 || frameBox.right > panelBox.right + 1) {
              wrong.push(`${figure.id}: chart frame sticks out of panel`)
            }
            if (svgBox.width > frameBox.width + 1 && getComputedStyle(frame).overflowX === "visible") {
              wrong.push(`${figure.id}: wide svg does not scroll in its own frame`)
            }
          }
          const table = figure.querySelector("table")
          if (table) {
            const tableBox = table.getBoundingClientRect()
            const wrap = table.parentElement
            const wrapBox = wrap.getBoundingClientRect()
            if (wrapBox.left < panelBox.left - 1 || wrapBox.right > panelBox.right + 1) {
              wrong.push(`${figure.id}: table frame sticks out of panel`)
            }
            if (tableBox.width > wrapBox.width + 1 && getComputedStyle(wrap).overflowX === "visible") {
              wrong.push(`${figure.id}: wide table does not scroll in its own frame`)
            }
          }
        }
        if (document.documentElement.scrollWidth > window.innerWidth) {
          wrong.push(`page is ${document.documentElement.scrollWidth}px wide`)
        }
        return wrong
      })()
      """,
      &assert(&1 == [], Enum.join(&1, "\n"))
    )
  end

  @tag viewport: %{width: 320, height: 568}
  test "forecast, net worth, reports, and year in review charts and tables fit and are readable at 320px",
       %{app: app, page: page} do
    page
    |> visit(app.url <> "/forecast")
    |> assert_live()
    |> assert_charts_readable_and_tables_fit()
    # Try a one-off cost at 320px
    |> fill_in("Amount", with: "500", exact: true)
    |> fill_in("When", with: "2026-08-01")
    |> click_button("Try it")
    |> assert_has(".tried", text: "$500.00")
    |> assert_charts_readable_and_tables_fit()
    # Net Worth at 320px
    |> visit(app.url <> "/net-worth")
    |> assert_live()
    |> assert_charts_readable_and_tables_fit()
    # Year in review at 320px
    |> visit(app.url <> "/year-in-review")
    |> assert_live()
    |> assert_charts_readable_and_tables_fit()
    # Reports at 320px
    |> visit(app.url <> "/reports")
    |> assert_live()
    |> assert_charts_readable_and_tables_fit()
  end

  @tag viewport: %{width: 320, height: 568}
  test "reports form works at 320px, panels stack vertically, and CSV/PDF can be saved", %{
    app: app,
    page: page
  } do
    page
    |> visit(app.url <> "/reports")
    |> assert_live()
    |> select("Period", option: "This month")
    |> assert_live()
    |> click("#report_category summary")
    |> check("Groceries")
    |> assert_has(".by-category .bars li", count: 1)
    |> evaluate(
      """
      (() => {
        const panel = document.getElementById("build").getBoundingClientRect()
        const fieldset = document.querySelector("#report_category fieldset").getBoundingClientRect()
        const cat = document.querySelector(".by-category").getBoundingClientRect()
        const merch = document.querySelector(".by-merchant").getBoundingClientRect()
        return {
          fieldsetFits: fieldset.left >= panel.left - 1 && fieldset.right <= panel.right + 1,
          stacked: merch.top >= cat.bottom - 1,
          noScroll: document.documentElement.scrollWidth <= window.innerWidth
        }
      })()
      """,
      fn info ->
        assert info["fieldsetFits"], "fieldsetFits=#{inspect(info)}"
        assert info["stacked"], "stacked=#{inspect(info)}"
        assert info["noScroll"], "noScroll=#{inspect(info)}"
      end
    )
    |> evaluate(
      """
      Promise.all([
        fetch(document.querySelector('#exports a[href*="/reports.csv"]').href).then(r => [r.status, r.headers.get('content-type')]),
        fetch(document.querySelector('#exports a[href*="/reports.pdf"]').href).then(r => [r.status, r.headers.get('content-type')])
      ])
      """,
      fn [[csv_status, csv_type], [pdf_status, pdf_type]] ->
        assert csv_status == 200
        assert csv_type =~ "text/csv"
        assert pdf_status == 200
        assert pdf_type =~ "application/pdf"
      end
    )
  end

  @tag viewport: %{width: 1280, height: 800}
  test "side-by-side panels sit next to each other when there is room", %{app: app, page: page} do
    page
    |> visit(app.url <> "/reports")
    |> assert_live()
    |> evaluate(
      """
      (() => {
        const cat = document.querySelector(".by-category").getBoundingClientRect()
        const merch = document.querySelector(".by-merchant").getBoundingClientRect()
        return merch.left >= cat.right - 1 && Math.abs(merch.top - cat.top) < 2
      })()
      """,
      &assert(&1)
    )
  end
end
