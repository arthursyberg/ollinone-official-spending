defmodule Spending.ReportsTest do
  @moduledoc "Reports by month, Category and merchant, beside another period."
  use SpendingWeb.ReportsCase, async: true

  defp months(view), do: rows(view, ".by-month table")

  test "shows money by month, Category and merchant, without counting what only moved", ctx do
    view = report(ctx.conn)
    assert length(months(view)) == 12

    assert Enum.take(months(view), -2) == [
             "May 2026 $2,000.00 $84.25 $1,915.75",
             "Jun 2026 $2,300.00 $425.25 $1,874.75"
           ]

    assert bars(view, "by-category", "out") == [
             {"Groceries", "−$140.50"},
             {"Eating out", "−$60.00"},
             {"Other", "−$9.00"}
           ]

    assert bars(view, "by-category", "in") == [{"Income", "$4,000.00"}]

    assert [
             {"Corner Market", "−$140.50"},
             {"Trattoria", "−$50.00"},
             {blue, "−$10.00"},
             {"Zzyzx", _}
           ] =
             bars(view, "by-merchant", "out")

    assert String.downcase(blue) == "blue cup"

    assert rows(view, ".money-flow table") == [
             "From Income $4,000.00",
             "To Groceries $140.50",
             "To Eating out $60.00",
             "To Other $9.00",
             "To Left over $3,790.50"
           ]
  end

  test "every figure opens the Transactions that come to it", ctx do
    view = report(ctx.conn, %{"compare" => "before", "period" => "month"})

    links =
      for link <- all(view, ".report a"),
          amount <- LazyHTML.query(link, ".amount"),
          do: {link |> LazyHTML.attribute("href") |> hd(), text(amount)}

    assert length(links) > 20

    for {path, amount} <- links do
      {:ok, list, _} = live(ctx.conn, path)

      assert texts(list, "#sum .amount") |> Enum.map(&String.trim_leading(&1, "+")) == [amount],
             path
    end
  end

  test "a report is about the days, Accounts, Categories, merchants and tags chosen", ctx do
    conn = ctx.conn
    list = conn |> report() |> element("#report_category") |> render()

    id = fn name ->
      hd(Regex.run(~r/value="([^"]+)"[^>]*>\s*<span>#{name}</, list, capture: :all_but_first))
    end

    spent = &bars(&1, "by-category", "out")

    for {fields, found} <- [
          {%{"period" => "days", "from" => "2026-06-03", "to" => "2026-06-04"},
           [{"Eating out", "−$56.00"}]},
          {%{"period" => "last_month"}, [{"Groceries", "−$80.25"}, {"Eating out", "−$4.00"}]},
          {%{"account" => Path.basename(ctx.card)}, [{"Eating out", "−$60.00"}]},
          {%{"category" => id.("Eating out › Coffee")}, [{"Eating out", "−$10.00"}]},
          {%{"category" => id.("Groceries") <> "\n" <> id.("Other")},
           [{"Groceries", "−$140.50"}, {"Other", "−$9.00"}]},
          {%{"merchant" => "blue cup\nZzyzx"}, [{"Eating out", "−$10.00"}, {"Other", "−$9.00"}]},
          {%{"tag" => "party"}, []}
        ],
        do: assert(spent.(report(conn, fields)) == found, inspect(fields))
  end

  test "the form changes the report, and its address opens it again", ctx do
    view = report(ctx.conn)
    ids = for path <- [ctx.checking, ctx.card], do: Path.basename(path)
    view |> form("#report", report: %{period: "month", account: [hd(ids)]}) |> render_change()
    path = assert_patch(view)
    assert path =~ "period=month" and path =~ hd(ids)

    assert bars(view, "by-category", "out") == [
             {"Groceries", "−$60.25"},
             {"Other", "−$9.00"}
           ]

    view |> form("#report", report: %{account: ids}) |> render_change()
    path = assert_patch(view)
    assert bars(view, "by-category", "out") |> length() == 3
    {:ok, again, _} = live(ctx.conn, path)
    assert bars(again, "by-category", "out") |> length() == 3

    # Days that make no sense are said, and the report stays.
    view |> form("#report", report: %{period: "days"}) |> render_change()
    assert render(view) =~ "Fill this in"

    assert view
           |> form("#report", report: %{from: "2026-06-02", to: "2026-06-01"})
           |> render_change() =~ "This is before the first day"

    assert bars(view, "by-category", "out") |> length() == 3
  end

  test "one period is compared with another", ctx do
    view = report(ctx.conn, %{"period" => "month", "compare" => "before"})

    assert texts(view, ".by-month .sums dd") == [
             "$1,874.75",
             "$2,300.00",
             "$425.25",
             "May 1, 2026 to May 31, 2026",
             "$1,915.75",
             "$2,000.00",
             "$84.25"
           ]

    assert bars(view, "by-category", "out") == [
             {"Groceries", "−$60.25", "−$80.25"},
             {"Eating out", "−$56.00", "−$4.00"},
             {"Other", "−$9.00", "$0.00"}
           ]

    assert texts(view, ".by-category [data-way=out] small") == [
             "$20.00 less",
             "$52.00 more",
             "$9.00 more"
           ]

    for {fields, before} <- [
          {%{"period" => "month", "compare" => "year"}, "Jun 1, 2025 to Jun 30, 2025"},
          {%{"period" => "last_12", "compare" => "before"}, "Jul 1, 2024 to Jun 30, 2025"},
          {%{"period" => "year", "compare" => "before"}, "Jan 1, 2025 to Dec 31, 2025"},
          {%{
             "period" => "days",
             "from" => "2026-06-10",
             "to" => "2026-06-12",
             "compare" => "before"
           }, "Jun 7, 2026 to Jun 9, 2026"},
          {%{"compare" => "days", "before_from" => "2026-05-01", "before_to" => "2026-05-03"},
           "May 1, 2026 to May 3, 2026"}
        ],
        do:
          assert(texts(report(ctx.conn, fields), ".sums .period dd") == [before], inspect(fields))
  end

  test "months are those of the User", ctx do
    {:ok, settings, _} = live(ctx.conn, "/settings")

    settings
    |> element("form:has([name='settings[month_start]'])")
    |> render_submit(%{settings: %{month_start: "4"}})

    view = report(ctx.conn, %{"period" => "month"})
    assert months(view) == ["Jun 4, 2026 $300.00 $419.25 −$119.25"]
  end

  test "each currency is a report of its own", ctx do
    euros = add_account(ctx.conn, name: "Euros", currency: "EUR")
    add_transaction(ctx.conn, euros, description: "Bakery", amount: "3", date: "2026-06-05")
    view = report(ctx.conn, %{"period" => "month"})
    assert texts(view, ".by-month h2") == ["By month in EUR", "By month in USD"]
    assert hd(bars(view, "by-merchant", "out")) == {"Bakery", "−€3.00"}
  end

  test "what nobody can see, or what makes no sense, isn't reported", ctx do
    ben = sign_in(ctx.app, "ben")
    query = "?" <> URI.encode_query(%{"account" => Path.basename(ctx.card)})

    for path <- ["/reports", "/reports.csv", "/reports.pdf", "/transactions.csv"] do
      assert_error_sent(404, fn -> get(ben, path <> query) end)
      assert get(ctx.conn, path <> query).status == 200
    end

    for query <- [
          "?period=days&from=nonsense",
          "?compare=lots",
          "?category=1",
          "?account=budget:1"
        ],
        file <- ["/reports.csv", "/reports.pdf"],
        do: assert_error_sent(404, fn -> get(ctx.conn, file <> query) end)

    assert ben |> report() |> render() =~ "There are no Transactions in it."
  end
end
