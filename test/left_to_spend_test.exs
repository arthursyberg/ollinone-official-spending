defmodule Spending.LeftToSpendTest do
  @moduledoc "What a User can still spend this month, in total and per day, and the sum behind it."
  use SpendingWeb.OverviewCase, async: true

  defp add(ctx, amount, date, fields \\ []) do
    direction = if String.starts_with?(amount, "+"), do: "credit", else: "debit"
    fields = [amount: String.trim(amount, "+"), date: date, direction: direction] ++ fields
    add_transaction(ctx.conn, fields[:account] || ctx.account, Keyword.delete(fields, :account))
  end

  defp add_goal(ctx, account, amount, date) do
    "/accounts/" <> id = account
    goal = %{name: "Trip", amount_text: amount, date: date, account_ids: [id]}
    ctx.conn |> open("/goals/new") |> form("#goal", goal: goal) |> render_submit()
  end

  test "what came in and is expected, less what was spent, bills to come and savings", ctx do
    add(ctx, "+3000", "2026-06-01", description: "Sold the piano")
    add(ctx, "100", "2026-06-03", description: "Market")
    add(ctx, "50", "2026-06-10", description: "Bookshop")
    repeat(ctx, "Phone", ["40"], ~w(2026-04-05 2026-05-05 2026-06-05))
    repeat(ctx, "Rent", ["1500"], ~w(2026-03-28 2026-04-28 2026-05-28))
    repeat(ctx, "Payroll", ["500"], ~w(2026-03-20 2026-04-20 2026-05-20), "credit")
    savings = add_account(ctx.conn, name: "Savings")
    # Three months until then
    add_goal(ctx, savings, "600", "2026-08-31")

    view = open(ctx.conn, "/")

    assert middle(view) ==
             ["Left to spend", "$1,610", "$107 a day for 15 days", "An estimate. See the sum"]

    sum = %{
      "in" => "+$3,000.00",
      "paychecks" => "+$500.00",
      "spent" => "−$190.00",
      "bills" => "−$1,500.00",
      "savings" => "−$200.00",
      "left" => "$1,610.00"
    }

    assert sum(view) == sum
    assert text(query(view, "#left-sum")) =~ "It is an estimate"
    assert behind(ctx.conn, view, "[data-part=in] a") == {"$3,000.00", ["Sold the piano"]}

    assert behind(ctx.conn, view, "[data-part=spent] a") ==
             {"$190.00", ["Bookshop", "Market", "Phone"]}

    for {part, path} <- [paychecks: "/bills", bills: "/bills", savings: "/goals"],
        do: assert(has_element?(view, "[data-part=#{part}] a[href='#{path}']"))

    # Setting the savings aside is what was planned, and only moves money.
    add(ctx, "200", "2026-06-12", description: "To savings")
    add(ctx, "+200", "2026-06-12", description: "Set aside", account: savings)
    assert sum(open(ctx.conn, "/")) == sum
  end

  test "with nothing at all, nothing is left", ctx do
    view = open(ctx.conn, "/")
    assert ["Left to spend", "$0", "$0 a day for 15 days", _] = middle(view)
    assert %{"savings" => "$0.00", "bills" => "$0.00", "left" => "$0.00"} = sum(view)
    view |> element("#left") |> render_click()
    refute has_element?(view, "#left-sum [data-part]")
  end

  test "below zero, it says how much the month is over", ctx do
    add(ctx, "+100", "2026-06-01")
    add(ctx, "220.50", "2026-06-02")
    view = open(ctx.conn, "/")
    assert ["This month is over by", "$121", "with 15 days to go", _] = middle(view)
    assert %{"left" => "−$120.50"} = sum(view)
  end

  test "a small amount keeps its decimals, and never says more than there is", ctx do
    add(ctx, "+20", "2026-06-01")
    assert ["Left to spend", "$20", "$1.33 a day for 15 days", _] = middle(open(ctx.conn, "/"))
    add(ctx, "+100.99", "2026-06-01")
    assert ["Left to spend", "$120", _, _] = middle(open(ctx.conn, "/"))
  end

  test "each currency has its own", ctx do
    # Dollars come first, as they were there first.
    TestClock.advance(ctx.app.clock, minute: 1)
    euros = add_account(ctx.conn, name: "Euros", currency: "EUR")
    add(ctx, "+300", "2026-06-01")
    add(ctx, "+1500", "2026-06-01", account: euros)
    add(ctx, "30", "2026-06-02", account: euros, category: "Groceries")

    view = open(ctx.conn, "/")
    assert ["Left to spend", "$300", "$20 a day for 15 days", _] = middle(view)
    assert bubbles(view) == []

    assert for(a <- query(view, "#currencies a"), do: text(a)) ==
             ["USD: $300 left", "EUR: €1,470 left"]

    view |> element("#currencies a", "EUR") |> render_click()
    assert ["Left to spend", "€1,470", "€98 a day for 15 days", _] = middle(view)
    assert bubbles(view) == ["Groceries €30"]
    # The month before is in the same one.
    view |> element("a", "Month before") |> render_click()
    assert ["Left over", "€0" | _] = middle(view)
  end

  test "the month is the User's own", ctx do
    add(ctx, "+100", "2026-05-19")
    add(ctx, "+300", "2026-05-20")
    add(ctx, "60", "2026-06-14")
    month_start(ctx.conn, 20)
    # Until Jun 19
    assert ["Left to spend", "$240", "$60 a day for 4 days", _] = middle(open(ctx.conn, "/"))
  end

  test "on the last day there is none to spread it over", ctx do
    add(ctx, "+90", "2026-06-01")

    for {time, note} <- [
          {~U[2026-06-29 12:00:00.000000Z], "$90 for 1 day"},
          {~U[2026-06-30 23:59:00.000000Z], "Today is the last day"}
        ] do
      TestClock.set(ctx.app.clock, time)
      view = ctx.app |> sign_in("ana") |> open("/")
      assert ["Left to spend", "$90", ^note, _] = middle(view)
      # A day is then measured by what each of the month could have had.
      if note =~ "last", do: assert(text(query(view, ".month-legend")) =~ "Up to $3 a day")
    end

    # Nothing is carried over.
    TestClock.set(ctx.app.clock, ~U[2026-07-01 00:00:00.000000Z])
    view = ctx.app |> sign_in("ana") |> open("/")
    assert ["Left to spend", "$0", "$0 a day for 30 days", _] = middle(view)
  end

  test "a month that has ended expects nothing and is no estimate", ctx do
    add(ctx, "+500", "2026-05-02")
    repeat(ctx, "Rent", ["300"], ~w(2026-03-28 2026-04-28 2026-05-28))
    add_goal(ctx, ctx.account, "9000", "2026-12-31")

    view = open(ctx.conn, "/")
    view |> element("a", "Month before") |> render_click()
    assert middle(view) == ["Left over", "$200", "This month has ended", "See the sum"]
    assert sum(view) == %{"in" => "+$500.00", "spent" => "−$300.00", "left" => "$200.00"}
    refute text(query(view, "#left-sum")) =~ "estimate"
    refute text(query(view, ".month-legend")) =~ "still to come"

    view |> element("a", "Month before") |> render_click()
    assert ["Went over by", "$300", "This month has ended", _] = middle(view)
  end

  test "a month that hasn't begun has none", ctx do
    view = open(ctx.conn, "/")
    view |> element("a", "Month after") |> render_click()
    assert text(query(view, "#month")) =~ "This month hasn't begun yet."
  end

  test "what went to a Shared Account that they don't count is spent", ctx do
    ben = sign_in(ctx.app, "ben")
    savings = add_account(ctx.conn, name: "Savings")
    add(ctx, "+900", "2026-06-01", description: "Sold the piano")
    add(ctx, "500", "2026-06-05", description: "Put away")
    add(ctx, "+500", "2026-06-05", description: "Set aside", account: savings)
    for path <- [ctx.account, savings], do: share(ctx.conn, path, "ben")
    count = &(ben |> open(&1) |> element("button", "Count it in my totals") |> render_click())

    count.(ctx.account)
    view = open(ben, "/")
    assert %{"in" => "+$900.00", "spent" => "−$500.00", "left" => "$400.00"} = sum(view)
    assert behind(ben, view, "[data-part=spent] a") == {"$500.00", ["Put away"]}
    assert %{"spent" => "$0.00", "left" => "$900.00"} = sum(open(ctx.conn, "/"))

    # A search of all he can see has both sides in it.
    assert text(query(open(ben, "/transactions?account=all&moved=yes"), "#transactions")) =~
             "Put away"

    count.(savings)
    assert %{"in" => "+$900.00", "left" => "$900.00"} = sum(open(ben, "/"))
  end

  test "only the Accounts that the User counts as their own are in it", ctx do
    ben = sign_in(ctx.app, "ben")
    add(ctx, "+100", "2026-06-01")
    share(ctx.conn, ctx.account, "ben")
    assert text(query(open(ben, "/"), "#month")) =~ "None of the Accounts you see"
    add_account(ben, name: "Bens")
    assert ["Left to spend", "$0" | _] = middle(open(ben, "/"))
    ben |> open(ctx.account) |> element("button", "Count it in my totals") |> render_click()
    assert ["Left to spend", "$100" | _] = middle(open(ben, "/"))
  end
end
