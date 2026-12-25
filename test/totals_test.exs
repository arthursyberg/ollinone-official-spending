defmodule Spending.TotalsTest do
  @moduledoc "Net, money in and money out for a month, by currency, and the Transactions behind each."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{app: app, conn: sign_in(app, "ana")}
  end

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  defp texts(view, selector), do: for(e <- query(view, selector), do: text(e))

  # Each currency's figures, by what they are.
  defp totals(view) do
    for one <- query(view, ".net-total") do
      for figure <- LazyHTML.query(one, "[data-total]"), into: %{} do
        [name] = LazyHTML.attribute(figure, "data-total")
        {name, figure |> LazyHTML.query(".amount") |> text()}
      end
    end
  end

  # What a click on that figure shows.
  defp behind(conn, view, name, n \\ 0) do
    [path] =
      view
      |> query(".net-total")
      |> Enum.at(n)
      |> LazyHTML.query("[data-total=#{name}]")
      |> LazyHTML.attribute("href")

    list = once(conn, path)
    {texts(list, "#sum .amount"), texts(list, "#transactions a > .amount")}
  end

  defp add(conn, account, amount, date, fields \\ []) do
    direction = if String.starts_with?(amount, "+"), do: "credit", else: "debit"
    fields = [amount: String.trim(amount, "+"), direction: direction, date: date] ++ fields
    add_transaction(conn, account, fields)
  end

  defp month_start(conn, day),
    do:
      conn
      |> once("/settings")
      |> form("#settings", settings: %{month_start: day})
      |> render_submit()

  test "every Credit and Debit counts, and a paid card bill is moved, not spent", ctx do
    checking = add_account(ctx.conn, name: "Checking")
    card = add_account(ctx.conn, name: "Card")
    add(ctx.conn, checking, "+2000", "2026-06-01")
    add(ctx.conn, card, "300.10", "2026-06-05")
    add(ctx.conn, card, "+20.05", "2026-06-06")
    add(ctx.conn, checking, "280", "2026-06-10")
    add(ctx.conn, card, "+280", "2026-06-12", description: "Thank you")
    add(ctx.conn, checking, "999", "2026-05-31")

    view = open(ctx.conn, "/")

    assert totals(view) == [
             %{
               "net" => "+$1,719.95",
               "in" => "$2,300.05",
               "in-moved" => "$280.00",
               "in-rest" => "$2,020.05",
               "out" => "$580.10",
               "out-moved" => "$280.00",
               "out-rest" => "$300.10"
             }
           ]

    assert behind(ctx.conn, view, "net") ==
             {["+$1,719.95"], ["+$280.00", "−$280.00", "+$20.05", "−$300.10", "+$2,000.00"]}

    assert behind(ctx.conn, view, "in") == {["$2,300.05"], ["+$280.00", "+$20.05", "+$2,000.00"]}
    assert behind(ctx.conn, view, "in-moved") == {["$280.00"], ["+$280.00"]}
    assert behind(ctx.conn, view, "in-rest") == {["$2,020.05"], ["+$20.05", "+$2,000.00"]}
    assert behind(ctx.conn, view, "out") == {["$580.10"], ["−$280.00", "−$300.10"]}
    assert behind(ctx.conn, view, "out-moved") == {["$280.00"], ["−$280.00"]}
    assert behind(ctx.conn, view, "out-rest") == {["$300.10"], ["−$300.10"]}
  end

  test "one Account has its own, in which moved money is still moved", ctx do
    checking = add_account(ctx.conn, name: "Checking")
    card = add_account(ctx.conn, name: "Card")
    add(ctx.conn, checking, "280", "2026-06-10")
    add(ctx.conn, checking, "5", "2026-06-11")
    add(ctx.conn, card, "+280", "2026-06-12", description: "Thank you")
    view = open(ctx.conn, checking)

    assert [%{"net" => "−$285.00", "out-moved" => "$280.00", "out-rest" => "$5.00"}] =
             totals(view)

    assert behind(ctx.conn, view, "net") == {["−$285.00"], ["−$5.00", "−$280.00"]}
  end

  test "a payment to an Account that Spending doesn't know is spent", ctx do
    checking = add_account(ctx.conn, name: "Checking")
    add(ctx.conn, checking, "280", "2026-06-10", description: "Card payment")
    # Somebody else's Account is none of ana's.
    ben = sign_in(ctx.app, "ben")
    add(ben, add_account(ben), "+280", "2026-06-10")

    assert [%{"out-moved" => "$0.00", "out-rest" => "$280.00"}] = totals(once(ctx.conn, "/"))
    assert [%{"in-moved" => "$0.00", "in-rest" => "$280.00"}] = totals(once(ben, "/"))
  end

  test "currencies are never added together", ctx do
    dollars = add_account(ctx.conn, name: "Dollars")
    euros = add_account(ctx.conn, name: "Euros", currency: "EUR")
    add(ctx.conn, dollars, "10", "2026-06-10")
    add(ctx.conn, euros, "+10", "2026-06-10")
    add(ctx.conn, euros, "3", "2026-06-11")
    view = open(ctx.conn, "/")

    assert [
             %{"net" => "+€7.00", "in" => "€10.00", "in-moved" => "€0.00", "out" => "€3.00"},
             %{"net" => "−$10.00", "in" => "$0.00", "out" => "$10.00", "out-moved" => "$0.00"}
           ] = totals(view)

    assert behind(ctx.conn, view, "net", 0) == {["+€7.00"], ["−€3.00", "+€10.00"]}
    assert behind(ctx.conn, view, "net", 1) == {["−$10.00"], ["−$10.00"]}
  end

  test "every digit counts", ctx do
    account = add_account(ctx.conn, currency: "KWD")
    for amount <- ~w(999999999999.999 0.001), do: add(ctx.conn, account, amount, "2026-06-10")
    assert [%{"out" => "KWD\u00A01,000,000,000,000.000"}] = totals(once(ctx.conn, "/"))
  end

  test "the month starts on the day the User chose, and any month can be looked at", ctx do
    account = add_account(ctx.conn)

    for {amount, date} <- [
          {"1", "2026-05-24"},
          {"2", "2026-05-25"},
          {"4", "2026-06-24"},
          {"8", "2026-06-25"}
        ],
        do: add(ctx.conn, account, amount, date)

    view = open(ctx.conn, "/")
    assert texts(view, "#period") == ["Jun 1, 2026 to Jun 30, 2026"]
    assert [%{"out" => "$12.00"}] = totals(view)

    assert month_start(ctx.conn, "25") =~ "Saved."
    view = open(ctx.conn, "/")
    assert texts(view, "#period") == ["May 25, 2026 to Jun 24, 2026"]
    assert [%{"out" => "$6.00"}] = totals(view)
    view |> element("a", "Month before") |> render_click()
    assert texts(view, "#period") == ["Apr 25, 2026 to May 24, 2026"]
    assert [%{"out" => "$1.00"}] = totals(view)
    assert behind(ctx.conn, view, "out") == {["$1.00"], ["−$1.00"]}
    for _ <- 1..2, do: view |> element("a", "Month after") |> render_click()
    assert texts(view, "#period") == ["Jun 25, 2026 to Jul 24, 2026"]
    assert [%{"out" => "$8.00"}] = totals(view)

    # It is only theirs.
    ben = sign_in(ctx.app, "ben")
    add_account(ben)
    assert texts(open(ben, "/"), "#period") == ["Jun 1, 2026 to Jun 30, 2026"]
  end

  test "a month that starts on a day that some months lack starts on their last", ctx do
    add_account(ctx.conn)
    month_start(ctx.conn, "31")
    view = open(ctx.conn, "/")

    periods =
      for _ <- 1..5 do
        [period] = texts(view, "#period")
        view |> element("a", "Month before") |> render_click()
        period
      end

    assert periods == [
             "May 31, 2026 to Jun 29, 2026",
             "Apr 30, 2026 to May 30, 2026",
             "Mar 31, 2026 to Apr 29, 2026",
             "Feb 28, 2026 to Mar 30, 2026",
             "Jan 31, 2026 to Feb 27, 2026"
           ]

    # Its last day is in it, and the next one starts another.
    for {day, period} <- [
          {~U[2026-06-29 23:59:00.000000Z], "May 31, 2026 to Jun 29, 2026"},
          {~U[2026-06-30 00:00:00.000000Z], "Jun 30, 2026 to Jul 30, 2026"}
        ] do
      TestClock.set(ctx.app.clock, day)
      assert texts(open(sign_in(ctx.app, "ana"), "/"), "#period") == [period]
    end
  end

  test "a day no month has is refused, and an address that makes no sense does no harm", ctx do
    view = open(ctx.conn, "/settings")

    for day <- ["0", "32", "", "x", nil] do
      settings = %{"time_zone" => "UTC", "month_start" => day}
      assert render_submit(view, "save", %{"settings" => settings}) =~ "Choose one from the list"
    end

    account = add_account(ctx.conn)
    add(ctx.conn, account, "3", "2026-06-10")

    for path <- ["/?month=x", "/?month=-99999-01-01", "/?month[]=1"],
        do: assert([%{"out" => "$3.00"}] = totals(once(ctx.conn, path)))

    for path <- [
          "/transactions?from=x&to=2026-06-01",
          "/transactions?from[]=1&way=x&currency[]=y",
          "/transactions?text[a]=b&tag[]=c&account[]=d&least[x]=1"
        ],
        do: assert(texts(open(ctx.conn, path), "#transactions a > .amount") == ["−$3.00"])
  end

  test "a list behind a total changes with what is changed in it", ctx do
    checking = add_account(ctx.conn, name: "Checking")
    add(ctx.conn, checking, "9", "2026-06-10", description: "Bakery")
    view = open(ctx.conn, "/")
    [path] = view |> query("[data-total=out-rest]") |> LazyHTML.attribute("href")
    list = open(ctx.conn, path)
    assert texts(list, "#sum .amount") == ["$9.00"]
    assert list |> element("a", "Show all") |> has_element?()
    add(ctx.conn, add_account(ctx.conn, name: "Card"), "+9", "2026-06-10")
    assert texts(open(ctx.conn, path), "#sum .amount") == ["$0.00"]
  end

  test "someone else sees nothing of it, whatever the address says", ctx do
    account = add_account(ctx.conn)
    add(ctx.conn, account, "9", "2026-06-10", description: "Present")
    ben = sign_in(ctx.app, "ben")
    add_account(ben)
    assert totals(once(ben, "/")) == []

    path =
      "/transactions?from=2026-06-01&to=2026-06-30&currency=USD&account=#{Path.basename(account)}"

    assert texts(open(ctx.conn, path), "#sum .amount") == ["−$9.00"]
    assert {404, _, _} = assert_error_sent(404, fn -> get(ben, path) end)
  end
end
