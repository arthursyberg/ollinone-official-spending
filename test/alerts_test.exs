defmodule Spending.AlertsTest do
  @moduledoc "What a User is told about Budgets, balances and Transactions, once for each problem."
  use SpendingWeb.BudgetCase, async: true
  import SpendingWeb.AlertCase

  setup ctx do
    Map.put(ctx, :account, add_account(ctx.conn, name: "Wallet", starting_balance: "5000"))
  end

  defp spend(ctx, amount, fields \\ []),
    do: add_transaction(ctx.conn, ctx.account, [amount: amount, category: "Gifts"] ++ fields)

  test "a Budget nearly spent, and over its limit, is one Alert until it no longer is", ctx do
    spend(ctx, "89")
    path = add_budget(ctx.conn, [ctx.account], %{"Gifts" => "100"})
    assert alerts(ctx.conn) == []

    spend(ctx, "1")
    assert [{"budget", "Home: Gifts has $10.00 left of $100.00."}] = alerts(ctx.conn)

    for _ <- 1..3 do
      TestClock.advance(ctx.app.clock, hour: 2)
      assert [_] = alerts(ctx.conn)
    end

    spend(ctx, "20")
    assert alerts(ctx.conn, "budget") == ["Home: Gifts is $10.00 over its limit of $100.00."]

    dismiss(ctx.conn, "budget")
    TestClock.advance(ctx.app.clock, hour: 2)
    spend(ctx, "5")
    assert alerts(ctx.conn) == []

    # Solved, and then there again
    change_budget(ctx.conn, path, [ctx.account], %{"Gifts" => "300"})
    assert alerts(ctx.conn) == []
    change_budget(ctx.conn, path, [ctx.account], %{"Gifts" => "120"})
    assert [_] = alerts(ctx.conn, "budget")

    TestClock.advance(ctx.app.clock, day: 20)
    assert alerts(ctx.conn) == []
  end

  test "the Overview has the most pressing one, and the page leads to what each is about", ctx do
    refute has_element?(open(ctx.conn, "/"), "#alerts-strip")
    path = spend(ctx, "500", description: "Sofa")
    text = "$500.00 went out of Wallet on Jun 15, 2026: Sofa."
    assert alerts(ctx.conn) == [{"large", text}]
    assert has_element?(open(ctx.conn, "/"), "#alerts-strip[href='/alerts']", text)
    assert has_element?(open(ctx.conn, "/alerts"), "#alerts a[href='#{path}']")
  end

  test "a large Transaction, for a week, unless it only moved", ctx do
    spend(ctx, "499.99")
    spend(ctx, "900", date: "2026-06-08")
    assert alerts(ctx.conn) == []
    spend(ctx, "900", date: "2026-06-09", description: "Bike")
    add_transaction(ctx.conn, ctx.account, amount: "800", direction: "credit", description: "Won")

    assert ["$800.00 came in to Wallet" <> _, "$900.00 went out of Wallet" <> _] =
             alerts(ctx.conn, "large")

    TestClock.advance(ctx.app.clock, day: 1)
    assert ["$800.00" <> _] = alerts(ctx.conn, "large")
    TestClock.advance(ctx.app.clock, day: 6)
    assert alerts(ctx.conn) == []

    jar = add_account(ctx.conn, name: "Jar")
    today = [date: "2026-06-22"]
    spend(ctx, "700", [description: "To jar"] ++ today)

    add_transaction(
      ctx.conn,
      jar,
      [amount: "700", direction: "credit", description: "From wallet"] ++ today
    )

    assert alerts(ctx.conn) == []
  end

  test "each User chooses which ones they get and from when on", ctx do
    ben = sign_in(ctx.app, "ben")
    bens = add_account(ben, name: "Bens")
    spend(ctx, "600")
    add_transaction(ben, bens, amount: "600")

    choose(ctx.conn, on: ["", "budget", "low"])
    assert alerts(ctx.conn) == []
    assert [_] = alerts(ben)

    choose(ctx.conn, on: ["", "budget", "large"], amounts: %{large: %{"USD" => "600.01"}})
    assert alerts(ctx.conn) == []
    choose(ctx.conn, amounts: %{large: %{"USD" => "50"}})
    assert [_] = alerts(ctx.conn)
    choose(ctx.conn, amounts: %{large: %{"USD" => ""}})
    assert alerts(ctx.conn) == []
    assert [_] = alerts(ben)

    add_budget(ctx.conn, [ctx.account], %{"Gifts" => "1000"})
    assert alerts(ctx.conn) == []
    choose(ctx.conn, budget_percent: "60")
    assert [{"budget", _}] = alerts(ctx.conn)
  end

  test "what makes no sense is refused, and changes nothing", ctx do
    for {fields, message} <- [
          {%{budget_percent: "0"}, "Write 1 to 100"},
          {%{budget_percent: "lots"}, "Write a whole number"},
          {%{bill_days: "31"}, "Write 1 to 30"},
          {%{bill_days: ""}, "Write a whole number"},
          {%{amounts: %{low: %{"USD" => "1.234"}}}, "USD has at most 2 decimals"},
          {%{amounts: %{large: %{"USD" => "-5"}}}, "Write an amount like"}
        ] do
      html = choose(ctx.conn, fields)
      assert html =~ message
      refute html =~ "Saved."
    end

    assert choose(ctx.conn, %{}) =~ "Saved."
    page = open(ctx.conn, "/alerts")
    assert has_element?(page, "#alerts_budget_percent[value='90']")
    assert has_element?(page, "#large-USD[value='500.00']")
  end

  test "limits are for each currency", ctx do
    yen = add_account(ctx.conn, name: "Yen", currency: "JPY")
    add_transaction(ctx.conn, yen, amount: "49999")
    assert alerts(ctx.conn) == []
    add_transaction(ctx.conn, yen, amount: "50000")
    assert ["¥50,000 went out of Yen" <> _] = alerts(ctx.conn, "large")
    choose(ctx.conn, amounts: %{large: %{"JPY" => "60000"}})
    assert alerts(ctx.conn) == []
    spend(ctx, "500")
    assert [_] = alerts(ctx.conn)
  end

  test "a low balance, only of a checking or savings Account", ctx do
    account = add_account(ctx.conn, name: "Daily", starting_balance: "99.99")
    assert alerts(ctx.conn) == []

    ctx.conn
    |> once(account <> "/edit")
    |> form("form", account: %{chosen_kind: "checking"})
    |> render_submit()

    assert alerts(ctx.conn) == [{"low", "Daily has $99.99, which is less than $100.00."}]
    add_transaction(ctx.conn, account, amount: "0.01", direction: "credit")
    assert alerts(ctx.conn) == []
  end
end
