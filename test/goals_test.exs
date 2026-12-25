defmodule Spending.GoalsTest do
  @moduledoc "Saving toward an amount: what counts, what is still to set aside, and that no money counts twice."
  use SpendingWeb.ReconnectCase, async: true

  defp all(conn, selector), do: conn |> open("/goals") |> render() |> query(selector)

  # What is there of what is wanted, by the Goal's name
  defp goals(conn) do
    for goal <- all(conn, "#goals > li"),
        do: {goal |> LazyHTML.query("h3") |> text(), goal |> LazyHTML.query(".saved") |> text()}
  end

  defp goal(conn, name),
    do: conn |> all("#goals > li") |> Enum.find(&(text(LazyHTML.query(&1, "h3")) == name))

  defp says(conn, name), do: conn |> goal(name) |> text()

  # What each Account gives a Goal
  defp from(conn, name),
    do: for(a <- conn |> goal(name) |> LazyHTML.query(".from a"), do: text(a))

  # This month's part, and what of it is still to set aside
  defp month(conn, currency \\ "USD") do
    for a <- all(conn, "#month [data-currency=#{currency}] .amount"), do: text(a)
  end

  defp ids(paths), do: for("/accounts/" <> id <- paths, do: id)

  defp fill(view, fields, accounts) do
    fields = Map.merge(%{name: "Trip", amount_text: "1000"}, Map.new(fields))
    form(view, "#goal", goal: Map.put(fields, :account_ids, ids(accounts)))
  end

  defp add_goal(conn, accounts, fields \\ []) do
    result = conn |> open("/goals/new") |> fill(fields, accounts) |> render_submit()
    assert {:error, {:live_redirect, %{to: "/goals"}}} = result
  end

  defp change_goal(conn, name) do
    path = conn |> goal(name) |> LazyHTML.query("a.change") |> LazyHTML.attribute("href") |> hd()
    {path, open(conn, path)}
  end

  defp put_in_account(conn, account, amount, date \\ "2026-06-15"),
    do: add_transaction(conn, account, amount: amount, direction: "credit", date: date)

  test "only the Accounts that were chosen count", ctx do
    savings = add_account(ctx.conn, name: "Savings", starting_balance: "250")
    jar = add_account(ctx.conn, name: "Jar", starting_balance: "30.50")
    add_account(ctx.conn, name: "Everyday", starting_balance: "4000")
    add_goal(ctx.conn, [savings, jar])
    assert goals(ctx.conn) == [{"Trip", "$280.50 of $1,000.00"}]
    assert Enum.sort(from(ctx.conn, "Trip")) == ["Jar $30.50", "Savings $250.00"]
    assert says(ctx.conn, "Trip") =~ "28%"

    {_, view} = change_goal(ctx.conn, "Trip")
    view |> fill([name: "Boat", amount_text: "280.50"], [jar, savings]) |> render_submit()
    assert goals(ctx.conn) == [{"Boat", "$280.50 of $280.50"}]
    assert says(ctx.conn, "Boat") =~ "Reached"

    {_, view} = change_goal(ctx.conn, "Boat")
    view |> fill([], [jar]) |> render_submit()
    assert goals(ctx.conn) == [{"Trip", "$30.50 of $1,000.00"}]
  end

  test "an Account that is below zero takes nothing from the others", ctx do
    savings = add_account(ctx.conn, name: "Savings", starting_balance: "250")
    checking = add_account(ctx.conn, name: "Checking", starting_balance: "-90")
    add_goal(ctx.conn, [savings, checking])
    assert goals(ctx.conn) == [{"Trip", "$250.00 of $1,000.00"}]
  end

  describe "two Goals with one Account" do
    test "split it in their order, and never claim the same money", ctx do
      savings = add_account(ctx.conn, starting_balance: "1200")
      add_goal(ctx.conn, [savings], name: "Trip")
      add_goal(ctx.conn, [savings], name: "Car", amount_text: "5000")

      assert goals(ctx.conn) == [
               {"Trip", "$1,000.00 of $1,000.00"},
               {"Car", "$200.00 of $5,000.00"}
             ]

      ctx.conn |> open("/goals") |> element("[aria-label='Move Car up']") |> render_click()

      assert goals(ctx.conn) == [
               {"Car", "$1,200.00 of $5,000.00"},
               {"Trip", "$0.00 of $1,000.00"}
             ]
    end

    test "leave it to the one that has no other", ctx do
      savings = add_account(ctx.conn, name: "Savings", starting_balance: "100")
      jar = add_account(ctx.conn, name: "Jar", starting_balance: "100")
      tin = add_account(ctx.conn, name: "Tin", starting_balance: "100")
      add_goal(ctx.conn, [savings, jar], name: "One", amount_text: "100")
      add_goal(ctx.conn, [jar, tin], name: "Two", amount_text: "100")
      add_goal(ctx.conn, [savings], name: "Three", amount_text: "150")

      assert goals(ctx.conn) == [
               {"One", "$100.00 of $100.00"},
               {"Two", "$100.00 of $100.00"},
               {"Three", "$100.00 of $150.00"}
             ]

      assert from(ctx.conn, "One") == ["Jar $100.00"]
      assert from(ctx.conn, "Two") == ["Tin $100.00"]
      assert from(ctx.conn, "Three") == ["Savings $100.00"]
    end
  end

  describe "what to set aside" do
    test "is spread over the months until the date", ctx do
      savings = add_account(ctx.conn, starting_balance: "100")
      # June, July and August
      add_goal(ctx.conn, [savings], date: "2026-09-01", amount_text: "1100")
      assert says(ctx.conn, "Trip") =~ "Set aside $333.34 each month to have it by Sep 1, 2026."
      assert month(ctx.conn) == ["$333.34", "$333.34"]

      put_in_account(ctx.conn, savings, "300")
      assert month(ctx.conn) == ["$333.34", "$33.34"]
      put_in_account(ctx.conn, savings, "50")
      assert month(ctx.conn) == ["$333.34", "$0.00"]
      assert shown(ctx.conn, "/goals") =~ "You are on track this month."

      # In July, what is left is spread again.
      TestClock.advance(ctx.app.clock, day: 20)
      assert month(ctx.conn) == ["$325.00", "$325.00"]
    end

    test "follows the User's own month", ctx do
      savings = add_account(ctx.conn, starting_balance: "0")
      put_in_account(ctx.conn, savings, "100", "2026-06-09")

      ctx.conn
      |> open("/settings")
      |> form("#settings", settings: %{month_start: "10"})
      |> render_submit()

      # From June 10 and from July 10
      add_goal(ctx.conn, [savings], date: "2026-08-10", amount_text: "300")
      assert month(ctx.conn) == ["$100.00", "$100.00"]
      put_in_account(ctx.conn, savings, "40", "2026-06-10")
      assert month(ctx.conn) == ["$100.00", "$60.00"]
    end

    test "counts what is put in one Account for two Goals, once", ctx do
      savings = add_account(ctx.conn, starting_balance: "0")
      add_goal(ctx.conn, [savings], name: "Trip", amount_text: "200", date: "2026-07-31")
      add_goal(ctx.conn, [savings], name: "Car", amount_text: "600", date: "2026-07-31")
      assert month(ctx.conn) == ["$400.00", "$400.00"]
      put_in_account(ctx.conn, savings, "150")
      assert month(ctx.conn) == ["$400.00", "$250.00"]
      put_in_account(ctx.conn, savings, "250")
      assert month(ctx.conn) == ["$400.00", "$0.00"]
    end

    test "isn't met by moving money between Accounts that count", ctx do
      savings = add_account(ctx.conn, name: "Savings", starting_balance: "100")
      jar = add_account(ctx.conn, name: "Jar", starting_balance: "0")
      add_goal(ctx.conn, [savings, jar], amount_text: "200", date: "2026-06-30")
      add_transaction(ctx.conn, savings, amount: "60", date: "2026-06-15")
      put_in_account(ctx.conn, jar, "60")
      assert month(ctx.conn) == ["$100.00", "$100.00"]
      # What is taken out has to come back.
      add_transaction(ctx.conn, savings, amount: "10", date: "2026-06-15")
      assert month(ctx.conn) == ["$100.00", "$110.00"]
    end

    test "is what is missing where a Goal was reached before", ctx do
      savings = add_account(ctx.conn, starting_balance: "1000")
      add_goal(ctx.conn, [savings], date: "2026-12-01")
      add_transaction(ctx.conn, savings, amount: "70", date: "2026-06-15")
      assert says(ctx.conn, "Trip") =~ "It was reached, but $70.00 is missing again."
      assert month(ctx.conn) == ["$0.00", "$70.00"]
    end

    test "needs a date, and one that hasn't passed", ctx do
      savings = add_account(ctx.conn, starting_balance: "100")
      add_goal(ctx.conn, [savings])
      assert says(ctx.conn, "Trip") =~ "Set a date to see what to set aside each month."
      assert month(ctx.conn) == []

      {_, view} = change_goal(ctx.conn, "Trip")
      view |> fill([date: "2026-06-16"], [savings]) |> render_submit()
      assert month(ctx.conn) == ["$900.00", "$900.00"]
      TestClock.advance(ctx.app.clock, day: 20)
      assert says(ctx.conn, "Trip") =~ "The date, Jun 16, 2026, has passed. $900.00 is missing."
      assert month(ctx.conn) == []

      # It can still be changed without another date.
      {_, view} = change_goal(ctx.conn, "Trip")
      view |> fill([name: "Later", date: "2026-06-16"], [savings]) |> render_submit()
      assert [{"Later", _}] = goals(ctx.conn)
    end

    test "is by currency", ctx do
      dollars = add_account(ctx.conn, name: "Dollars", starting_balance: "100")
      # The oldest one's currency is chosen at first.
      TestClock.advance(ctx.app.clock, minute: 1)
      euros = add_account(ctx.conn, name: "Euros", currency: "EUR", starting_balance: "40")
      add_goal(ctx.conn, [dollars], date: "2026-06-30")

      view = open(ctx.conn, "/goals/new")
      refute has_element?(view, "#goal label", "Euros")
      view |> form("#goal", goal: %{currency: "EUR"}) |> render_change()
      refute has_element?(view, "#goal label", "Dollars")

      view
      |> fill([name: "Rome", amount_text: "50", date: "2026-06-30"], [euros])
      |> render_submit()

      assert goals(ctx.conn) == [{"Trip", "$100.00 of $1,000.00"}, {"Rome", "€40.00 of €50.00"}]
      assert month(ctx.conn, "USD") == ["$900.00", "$900.00"]
      assert month(ctx.conn, "EUR") == ["€10.00", "€10.00"]
    end
  end

  test "what makes no sense is refused", ctx do
    assert shown(ctx.conn, "/goals/new") =~ "Add an Account first"
    savings = add_account(ctx.conn, starting_balance: "100")
    card = add_account(ctx.conn, name: "Visa", chosen_kind: "card", starting_balance: "-5")
    view = open(ctx.conn, "/goals/new")
    refute has_element?(view, "#goal label", "Visa")

    for {fields, accounts, error} <- [
          {%{name: " "}, [savings], "Fill this in"},
          {%{amount_text: ""}, [savings], "Fill this in"},
          {%{amount_text: "0"}, [savings], "Write an amount above zero"},
          {%{amount_text: "much"}, [savings], "Write an amount like"},
          {%{date: "2026-06-15"}, [savings], "Choose a day still to come"},
          {%{date: "9026-06-15"}, [savings], "Check the year"},
          {%{}, [], "Choose at least one Account"}
        ],
        do: assert(view |> fill(fields, accounts) |> render_submit() =~ error)

    # Whatever the page offered
    params = %{"name" => "Trip", "amount_text" => "5", "account_ids" => ids([card])}
    assert render_submit(view, "save", %{"goal" => params}) =~ "Choose at least one Account"
    assert goals(ctx.conn) == []
  end

  test "a Goal is deleted, and its money is free for the next", ctx do
    savings = add_account(ctx.conn, starting_balance: "1000")
    add_goal(ctx.conn, [savings], name: "Trip")
    add_goal(ctx.conn, [savings], name: "Car")
    {_, view} = change_goal(ctx.conn, "Trip")
    assert {:error, {:live_redirect, _}} = view |> element("button", "Delete") |> render_click()
    assert goals(ctx.conn) == [{"Car", "$1,000.00 of $1,000.00"}]
    # Without its Account, it stays, with nothing in it.
    erase(ctx, savings)
    assert goals(ctx.conn) == [{"Car", "$0.00 of $1,000.00"}]
  end

  test "a bank's Account counts by what the bank says, and still does under a new id", ctx do
    history(ctx)
    connect(ctx)
    [{_, path}] = accounts(ctx.conn)
    add_goal(ctx.conn, [path], amount_text: "5000", date: "2026-06-30")
    [{"Trip", before}] = goals(ctx.conn)
    # This month $38.25 went out.
    assert before == "$2,049.75 of $5,000.00"
    assert month(ctx.conn) == ["$2,912.00", "$2,950.25"]

    disconnect(ctx)
    ctx = renew(ctx)
    connect(ctx)
    assert goals(ctx.conn) == [{"Trip", before}]
    [{_, path}] = accounts(ctx.conn)
    erase(ctx, path)
    assert [{"Trip", "$0.00 of $5,000.00"}] = goals(ctx.conn)
  end

  test "nobody else sees a Goal or can count another's Account", ctx do
    savings = add_account(ctx.conn, name: "Joint", starting_balance: "100")
    add_goal(ctx.conn, [savings], name: "Secret ring")
    {path, _} = change_goal(ctx.conn, "Secret ring")
    ben = sign_in(ctx.app, "ben")
    share(ctx.conn, savings, "ben")

    assert goals(ben) == []
    for page <- ["/goals", "/", savings], do: refute(shown(ben, page) =~ "Secret ring")
    assert_error_sent(404, fn -> get(ben, path) end)
    assert_error_sent(404, fn -> get(ben, "/goals/not-an-id") end)

    # Its money may already count toward a Goal of its owner's.
    add_account(ben, name: "Tin", starting_balance: "1")
    view = open(ben, "/goals/new")
    refute has_element?(view, "#goal label", "Joint")
    params = %{"name" => "Trip", "amount_text" => "5", "account_ids" => ids([savings])}
    assert render_submit(view, "save", %{"goal" => params}) =~ "Choose at least one Account"
  end
end
