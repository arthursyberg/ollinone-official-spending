defmodule Spending.YearInReviewTest do
  @moduledoc "A year beside the one before, whatever there is of either."
  use SpendingWeb.ReportsCase, async: true

  defp year(conn, year \\ nil) do
    {:ok, view, _} = live(conn, "/year-in-review" <> if(year, do: "?year=#{year}", else: ""))
    view
  end

  defp highlights(view) do
    for e <- all(view, ".highlights > div"), into: %{} do
      [what] = LazyHTML.attribute(e, "data-highlight")
      {what, e |> LazyHTML.query("dd") |> Enum.map_join(" ", &text/1)}
    end
  end

  defp sums(view), do: texts(view, ".by-month .sums dd")

  test "a year still running is compared with the same days of the year before", ctx do
    for {name, amount, date, fields} <- [
          {"Acme", "1500", "2025-03-01", [category: "Income › Paycheck", direction: "credit"]},
          {"Corner Market", "200", "2025-06-15", [category: "Groceries"]},
          {"Trattoria", "10", "2025-05-02", [category: "Eating out"]},
          # After those days
          {"Corner Market", "999", "2025-06-16", [category: "Groceries"]}
        ],
        do: add(ctx.conn, ctx.checking, name, amount, date, fields)

    {:ok, _, html} =
      ctx.conn
      |> report()
      |> element(".within a", "Year in review")
      |> render_click()
      |> follow_redirect(ctx.conn)

    assert html =~ "Jan 1, 2026 to Jun 15, 2026, compared with the same days of 2025"
    view = year(ctx.conn)

    assert sums(view) == [
             "$3,790.50",
             "$4,300.00",
             "$509.50",
             "Jan 1, 2025 to Jun 15, 2025",
             "$1,290.00",
             "$1,500.00",
             "$210.00"
           ]

    # The money that moved to the card isn't spent.
    assert highlights(view) == %{
             "spent" => "$209.50 $0.50 less than before",
             "month" => "$125.25 Jun 1, 2026 to Jun 15, 2026",
             "more" => "Eating out $50.00 more than before",
             "less" => "Groceries $59.50 less than before"
           }

    assert {"Groceries", "−$140.50", "−$200.00"} in bars(view, "by-category", "out")

    assert texts(view, ".since") == [
             "Your Transactions only start on Mar 1, 2025, so 2025 isn't complete."
           ]
  end

  test "a year that is over is compared with the whole one before", ctx do
    for {amount, date} <- [{"30", "2024-01-01"}, {"40", "2024-12-31"}, {"50", "2025-12-31"}],
        do: add(ctx.conn, ctx.checking, "Shop", amount, date)

    view = year(ctx.conn, 2025)
    assert text(all(view, "#days")) == "Jan 1, 2025 to Dec 31, 2025, compared with 2024"
    assert List.last(sums(view)) == "$70.00"
    assert texts(view, ".since") == []

    # From year to year, as far as there is something
    view |> element("#year a", "Year before") |> render_click()
    assert text(all(view, "#days")) == "Jan 1, 2024 to Dec 31, 2024"
    assert render(view) =~ "There is nothing from 2023 to compare with."
    refute has_element?(view, "#year a", "Year before")
    refute has_element?(year(ctx.conn), "#year a", "Year after")
  end

  test "without anything the year before, or in it, it says so", ctx do
    view = year(ctx.conn)
    assert render(view) =~ "There is nothing from the same days of 2025 to compare with."
    assert length(sums(view)) == 3
    assert Map.keys(highlights(view)) == ["month", "spent"]

    assert texts(view, ".since") == [
             "Your Transactions only start on May 1, 2026, so 2026 isn't complete."
           ]

    for {conn, asked} <- [{ctx.conn, 2025}, {sign_in(ctx.app, "ben"), nil}] do
      view = year(conn, asked)
      assert render(view) =~ "There are no Transactions in it."
      assert texts(view, ".report") == []
    end

    # What is no year, or none yet, is as if nothing was asked.
    for asked <- ["x", 2027, -3, "2026x"],
        do: assert(text(all(year(ctx.conn, asked), "#year nav b")) == "2026")
  end

  test "early in a year, the last one with something in it is shown", ctx do
    TestClock.set(ctx.app.clock, ~U[2027-01-02 12:00:00.000000Z])
    conn = sign_in(ctx.app, "ana")
    assert text(all(year(conn), "#days")) == "Jan 1, 2026 to Dec 31, 2026"
  end

  test "a leap day is compared with the last of February", ctx do
    TestClock.set(ctx.app.clock, ~U[2028-02-29 12:00:00.000000Z])
    conn = sign_in(ctx.app, "ana")
    for date <- ["2028-02-29", "2027-02-28"], do: add(conn, ctx.checking, "Shop", "5", date)
    assert "Jan 1, 2027 to Feb 28, 2027" in sums(year(conn))
  end

  test "every figure opens the Transactions that come to it, and the report has the same", ctx do
    add(ctx.conn, ctx.checking, "Corner Market", "200", "2025-06-10", category: "Groceries")
    view = year(ctx.conn)

    links =
      for link <- all(view, ".report a"),
          amount <- LazyHTML.query(link, ".amount"),
          do: {link |> LazyHTML.attribute("href") |> hd(), text(amount)}

    assert length(links) > 15

    for {path, amount} <- links do
      {:ok, list, _} = live(ctx.conn, path)
      assert texts(list, "#sum .amount") |> Enum.map(&String.trim_leading(&1, "+")) == [amount]
    end

    [report, pdf] = all(view, "#year .actions a") |> LazyHTML.attribute("href")
    {:ok, full, _} = live(ctx.conn, report)
    assert sums(full) == sums(view)
    assert "%PDF" <> _ = get(ctx.conn, pdf).resp_body
  end

  test "the months are those of the User, cut off where the year is", ctx do
    {:ok, settings, _} = live(ctx.conn, "/settings")

    settings
    |> element("form:has([name='settings[month_start]'])")
    |> render_submit(%{settings: %{month_start: "4"}})

    view = year(ctx.conn)
    months = rows(view, ".by-month table")
    assert length(months) == 7
    assert hd(months) == "Jan 1, 2026 $0.00 $0.00 $0.00"
    assert List.last(months) == "Jun 4, 2026 $300.00 $419.25 −$119.25"
    assert highlights(view)["month"] == "$119.25 Jun 4, 2026 to Jun 15, 2026"
  end

  test "each currency is a review of its own, compared if it can be", ctx do
    euros = add_account(ctx.conn, name: "Euros", currency: "EUR")
    for date <- ["2025-06-05", "2026-06-05"], do: add(ctx.conn, euros, "Bakery", "3", date)
    view = year(ctx.conn)
    assert Enum.take(texts(view, ".report h2"), 2) == ["2026 in EUR", "Age of Money in EUR"]
    assert length(texts(view, "[data-currency=EUR] .by-month .sums dd")) == 7
    assert length(texts(view, "[data-currency=USD] .by-month .sums dd")) == 3
  end
end
