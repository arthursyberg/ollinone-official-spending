defmodule Spending.BudgetsTest do
  @moduledoc "Limits by Category: what counts, what is suggested, and what is refused."
  use SpendingWeb.BudgetCase, async: true

  defp spend(conn, account, amount, category, date \\ "2026-06-10", fields \\ []) do
    fields = [amount: amount, category: category, date: date] ++ fields
    add_transaction(conn, account, fields)
  end

  defp value(view, category) do
    view
    |> query("input[aria-label='#{category}']")
    |> LazyHTML.attribute("value")
    |> List.first()
  end

  test "a limit shows what is left of it, and what is over", %{conn: conn} do
    card = add_account(conn, name: "Card")
    cash = add_account(conn, name: "Cash")
    add_budget(conn, [card], %{"Groceries" => "200", "Gifts" => "50.50", "Family › Pets" => "0"})

    spend(conn, card, "88.25", "Groceries")
    spend(conn, card, "60", "Gifts")
    # Not this month, not there, and not for either
    spend(conn, card, "11", "Groceries", "2026-05-31")
    spend(conn, cash, "12", "Groceries")
    spend(conn, card, "13", "Fun › Books")

    assert limits(conn) == %{
             "Groceries" => "$111.75 left, $88.25 of $200.00 spent",
             "Gifts" => "$9.50 over, $60.00 of $50.50 spent",
             "Family › Pets" => "$0.00 left, $0.00 of $0.00 spent"
           }

    # Money that comes back is there to spend again.
    spend(conn, card, "20", "Gifts", "2026-06-11", direction: "credit")
    assert limits(conn)["Gifts"] == "$10.50 left, $40.00 of $50.50 spent"
  end

  test "a limit counts for all that is in its Category, and each purchase for one limit", %{
    conn: conn
  } do
    card = add_account(conn)
    path = add_budget(conn, [card], %{"Eating out" => "100", "Travel › Hotels" => "300"})
    spend(conn, card, "30", "Eating out › Coffee")
    spend(conn, card, "20", "Eating out")
    spend(conn, card, "250", "Travel › Hotels")
    spend(conn, card, "400", "Travel › Flights")

    assert limits(conn) == %{
             "Eating out" => "$50.00 left, $50.00 of $100.00 spent",
             "Travel › Hotels" => "$50.00 left, $250.00 of $300.00 spent"
           }

    both = %{"Eating out" => "100", "Eating out › Coffee" => "20"}

    assert conn |> open(path) |> fill_budget([card], both) =~
             "The Category it is in has an amount already"

    assert map_size(limits(conn)) == 2
  end

  test "each opens the Transactions behind it", %{conn: conn} do
    accounts =
      [card, cash, _] = for name <- ["Card", "Cash", "Jar"], do: add_account(conn, name: name)

    path = add_budget(conn, [card, cash], %{"Eating out" => "100"})
    for account <- accounts, do: spend(conn, account, "30", "Eating out › Coffee")
    spend(conn, cash, "7", "Eating out", "2026-06-11", description: "Soup")
    spend(conn, cash, "8", "Gifts")
    spend(conn, cash, "9", "Eating out", "2026-05-11")
    assert limits(conn)["Eating out"] == "$33.00 left, $67.00 of $100.00 spent"

    [behind] = conn |> budget() |> LazyHTML.query(".limits a") |> LazyHTML.attribute("href")

    assert conn |> rows(behind) |> Enum.map(& &1.amount) |> Enum.sort() == [
             "-$30.00",
             "-$30.00",
             "-$7.00"
           ]

    page = open(conn, behind)
    assert page |> query("#sum") |> text() == "−$67.00"
    assert has_element?(page, "option[selected]", "Those of the Budget")

    # A search that was saved from it still opens once the Budget is gone.
    conn |> open(path) |> element("button", "Delete") |> render_click()
    assert rows(conn, behind) == []
  end

  test "a split counts by its parts, and what moved between Accounts for nothing", %{conn: conn} do
    card = add_account(conn, name: "Card")
    savings = add_account(conn, name: "Savings")
    add_budget(conn, [card, savings], %{"Groceries" => "100", "Gifts" => "100", "Other" => "100"})
    path = spend(conn, card, "50", "Groceries")
    view = open(conn, path)
    sort = %{"transaction" => %{"edit" => %{"splits_sort" => ["new"]}}}
    view |> form("#transaction") |> render_change(sort)
    splits = %{"0" => %{"category_id" => option(view, "Gifts"), "amount_text" => "15"}}
    view |> form("#transaction", transaction: %{edit: %{splits: splits}}) |> render_submit()

    spend(conn, card, "70", "Other", "2026-06-12")
    add_transaction(conn, savings, amount: "70", direction: "credit", date: "2026-06-12")

    assert limits(conn) == %{
             "Groceries" => "$65.00 left, $35.00 of $100.00 spent",
             "Gifts" => "$85.00 left, $15.00 of $100.00 spent",
             "Other" => "$100.00 left, $0.00 of $100.00 spent"
           }
  end

  test "is by the User's own month and in one currency", %{conn: conn, app: app} do
    dollars = add_account(conn, name: "Dollars")
    TestClock.advance(app.clock, minute: 1)
    euros = add_account(conn, name: "Euros", currency: "EUR")

    conn
    |> open("/settings")
    |> form("#settings", settings: %{month_start: "10"})
    |> render_submit()

    spend(conn, dollars, "5", "Groceries", "2026-06-09")
    spend(conn, dollars, "7", "Groceries", "2026-06-10")
    spend(conn, euros, "9", "Groceries", "2026-06-10")
    add_budget(conn, [dollars], %{"Groceries" => "10"})
    assert limits(conn)["Groceries"] == "$3.00 left, $7.00 of $10.00 spent"
    assert conn |> budget() |> text() =~ "Jun 10, 2026 to Jul 9, 2026"

    view = open(conn, "/budgets/new")
    view |> form("#budget", budget: %{currency: "EUR"}) |> render_change()
    refute has_element?(view, ".choices label", "Dollars")
    fill_budget(view, [euros], %{"Groceries" => "10"}, name: "Rome")
    assert limits(conn, "Rome")["Groceries"] == "€1.00 left, €9.00 of €10.00 spent"
  end

  test "limits are suggested from what past months came to", %{conn: conn} do
    card = add_account(conn, name: "Card")
    cash = add_account(conn, name: "Cash")
    # The first month with anything in it is April.
    spend(conn, card, "100", "Groceries", "2026-04-20")
    spend(conn, card, "51", "Groceries", "2026-05-20")
    spend(conn, card, "30", "Eating out › Coffee", "2026-05-21")
    spend(conn, card, "999", "Groceries", "2026-06-02")
    spend(conn, cash, "80", "Groceries", "2026-05-20")
    spend(conn, card, "700", "Income", "2026-05-20", direction: "credit")

    view = open(conn, "/budgets/new")
    ids = for "/accounts/" <> id <- [card], do: id
    view |> form("#budget", budget: %{account_ids: ids, name: "Home"}) |> render_change()
    assert has_element?(view, ".row", "about $76.00 a month")
    view |> element("button", "Fill in what I spent before") |> render_click()
    assert value(view, "Groceries") == "76.00"
    assert value(view, "Eating out") == "15.00"
    for none <- ["Eating out › Coffee", "Income", "Gifts"], do: assert(value(view, none) == nil)

    # It only fills in what is empty, and never one that is in another with an amount.
    view = open(conn, "/budgets/new")
    amounts = %{category_id(conn, "Eating out › Coffee") => "9"}
    view |> form("#budget", budget: %{account_ids: ids, amounts: amounts}) |> render_change()
    view |> element("button", "Fill in what I spent before") |> render_click()
    assert value(view, "Eating out › Coffee") == "9"
    assert value(view, "Eating out") == nil

    assert {:error, {:live_redirect, _}} =
             view |> form("#budget", budget: %{name: "Home"}) |> render_submit()

    assert Map.keys(limits(conn)) == ["Eating out › Coffee", "Groceries"]
  end

  test "what makes no sense is refused", %{conn: conn} do
    assert shown(conn, "/budgets/new") =~ "Add an Account first"
    card = add_account(conn)
    view = open(conn, "/budgets/new")
    refute has_element?(view, ".error")

    for {accounts, limits, fields, error} <- [
          {[card], %{"Gifts" => "5"}, [name: " "], "Fill this in"},
          {[], %{"Gifts" => "5"}, [], "Choose at least one Account"},
          {[card], %{}, [], "Write an amount for at least one Category"},
          {[card], %{"Gifts" => "much"}, [], "Write an amount like"},
          {[card], %{"Gifts" => "-5"}, [], "Write an amount like"},
          {[card], %{"Gifts" => "5.001"}, [], "at most 2 decimals"}
        ],
        do: assert(fill_budget(view, accounts, limits, [name: "Home"] ++ fields) =~ error)

    assert open(conn, "/budgets") |> query(".budget") |> Enum.count() == 0
  end

  test "one is deleted, and so is an Account it covers", %{conn: conn} do
    card = add_account(conn, name: "Card")
    path = add_budget(conn, [card], %{"Gifts" => "50"})
    spend(conn, card, "20", "Gifts")
    conn |> open(card <> "/delete") |> element("button", "Delete") |> render_click()
    assert limits(conn)["Gifts"] == "$50.00 left, $0.00 of $50.00 spent"
    conn |> open(path) |> element("button", "Delete") |> render_click()
    assert shown(conn, "/budgets") =~ "You have no Budgets yet."
  end

  test "when a Category goes, its limit joins that of the one that gets its Transactions", ctx do
    %{conn: conn} = ctx
    card = add_account(conn)
    for name <- ["Toys", "Games", "Cards"], do: add_category(conn, name: name)
    spend(conn, card, "5", "Toys")

    add_budget(conn, [card], %{
      "Toys" => "10",
      "Fun" => "20",
      "Games" => "1",
      "Travel › Hotels" => "4",
      "Cards" => "7"
    })

    delete = fn name, to ->
      view = open(conn, "/categories/#{category_id(conn, name)}/delete")
      view |> form("#delete", delete: %{to: option(view, to)}) |> render_submit()
    end

    delete.("Toys", "Fun › Books")
    assert limits(conn)["Fun"] == "$25.00 left, $5.00 of $30.00 spent"
    delete.("Games", "Travel")
    assert limits(conn)["Travel"] == "$5.00 left, $0.00 of $5.00 spent"
    delete.("Cards", "Family › Pets")
    assert limits(conn)["Family › Pets"] == "$7.00 left, $0.00 of $7.00 spent"
    assert map_size(limits(conn)) == 3
  end
end
