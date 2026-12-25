defmodule Spending.AccountKindsTest do
  @moduledoc "What kind each Account is, what is owed on it, and its User's own name and group for it."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    %{app: app, simplefin: app.simplefin, bank: bank, conn: sign_in(app, "ana")}
  end

  defp connect(ctx), do: connect_simplefin(ctx.conn, StandInSimpleFIN.setup_token(ctx.simplefin))

  # Stops after the first of the first sync's requests, to change what the bank
  # says before the next.
  defp connect_partly(ctx) do
    StandInSimpleFIN.hold(ctx.simplefin)
    {:ok, view, _} = live(ctx.conn, "/connections")
    token = StandInSimpleFIN.setup_token(ctx.simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    StandInSimpleFIN.release(ctx.simplefin, 1)
    until(fn -> render(view) =~ "so far" end)
    view
  end

  defp go_on(ctx, view) do
    StandInSimpleFIN.release(ctx.simplefin)
    until(fn -> render(view) =~ "All your history is in" end)
  end

  # It settled then, but the bank tells only now.
  defp late_purchase(ctx, account, amount) do
    on = ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-50)
    StandInSimpleFIN.add_transaction(ctx.simplefin, account, amount: amount, on: on)
  end

  defp cards(conn) do
    {:ok, view, _} = live(conn, "/")

    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("#accounts a")
    |> Enum.map(&text/1)
  end

  defp card(conn, name), do: Enum.find(cards(conn), &String.starts_with?(&1, name))

  defp open(conn, name) do
    {:ok, view, _} = live(conn, "/")

    {:ok, view, _} =
      view |> element("#accounts a", name) |> render_click() |> follow_redirect(conn)

    view
  end

  defp change(conn, name, fields) do
    {:ok, view, _} =
      conn |> open(name) |> element("a", "Change") |> render_click() |> follow_redirect(conn)

    view |> form("#account", account: fields) |> render_submit() |> follow_redirect(conn)
  end

  defp text(html) when is_binary(html), do: html |> LazyHTML.from_fragment() |> text()

  defp text(html) do
    html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  test "the kind is told from the name, and an unsure guess is marked To Review", ctx do
    sure = [
      {"Everyday Checking", "Checking"},
      {"High-Yield Savings", "Savings"},
      {"Money Market", "Savings"},
      {"Visa Signature ...1234", "Credit card"},
      {"Home Equity Line of Credit", "Loan"},
      {"30 Year Mortgage", "Loan"},
      {"Roth IRA", "Investment"},
      {"Acme 401(k)", "Investment"}
    ]

    unsure = [
      {"Cardinal", "Checking"},
      {"Sapphire", "Credit card"},
      {"Savings Secured Visa", "Credit card"}
    ]

    for {name, _} <- sure ++ unsure,
        do: StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: name)

    connect(ctx)

    for {name, kind} <- sure, do: assert(card(ctx.conn, name) == "#{name} $0.00 #{kind}")

    for {name, kind} <- unsure,
        do: assert(card(ctx.conn, name) == "#{name} $0.00 #{kind} To Review")
  end

  test "a name that says nothing leaves the holdings, the bank and the balance", ctx do
    %{simplefin: simplefin, bank: bank} = ctx
    holdings = [%{id: "H1", symbol: "VTI", shares: "3"}]
    StandInSimpleFIN.add_account(simplefin, bank, name: "Individual", holdings: holdings)
    lender = StandInSimpleFIN.add_bank(simplefin, "Rocket Mortgage")
    StandInSimpleFIN.add_account(simplefin, lender, name: "Home", balance: "-1000")
    StandInSimpleFIN.add_account(simplefin, bank, name: "Number 1", balance: "-20")
    StandInSimpleFIN.add_account(simplefin, bank, name: "Number 2", balance: "20")
    connect(ctx)

    assert card(ctx.conn, "Individual") == "Individual $0.00 Investment"
    assert card(ctx.conn, "Home") == "Home $1,000.00 owed Loan To Review"
    assert card(ctx.conn, "Number 1") == "Number 1 $20.00 owed Credit card To Review"
    assert card(ctx.conn, "Number 2") == "Number 2 $20.00 Checking To Review"
  end

  test "money owed is shown so whichever sign the bank gives it", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx
    below = StandInSimpleFIN.add_account(simplefin, bank, name: "Visa", balance: "-100")

    above =
      StandInSimpleFIN.add_account(simplefin, bank,
        name: "Mastercard",
        balance: "-100",
        reversed: true
      )

    # Paid too much, so that the sign alone would mislead.
    too_much = StandInSimpleFIN.add_account(simplefin, bank, name: "Amex", balance: "50")

    reversed_too_much =
      StandInSimpleFIN.add_account(simplefin, bank, name: "Loan", balance: "50", reversed: true)

    view = connect_partly(ctx)
    assert card(conn, "Visa") == "Visa $100.00 owed Credit card"
    # Nothing has moved yet, so what is above zero is only probably owed.
    assert card(conn, "Mastercard") == "Mastercard $100.00 owed Credit card To Review"
    assert card(conn, "Amex") == "Amex $50.00 owed Credit card To Review"

    for account <- [below, above, too_much, reversed_too_much],
        do: late_purchase(ctx, account, "-12.50")

    go_on(ctx, view)
    assert card(conn, "Visa") == "Visa $112.50 owed Credit card"
    assert card(conn, "Mastercard") == "Mastercard $112.50 owed Credit card"
    assert card(conn, "Amex") == "Amex $37.50 in credit Credit card"
    assert card(conn, "Loan") == "Loan $37.50 in credit Loan"
  end

  test "a card whose whole history is in needs no movement", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank, name: "Visa", reversed: true)
    StandInSimpleFIN.add_transaction(simplefin, account, amount: "-30")
    StandInSimpleFIN.add_transaction(simplefin, account, amount: "10")
    connect(ctx)
    assert card(conn, "Visa") == "Visa $20.00 owed Credit card"
  end

  test "the User flips what is owed, and the bank's movements don't flip it back", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx

    account =
      StandInSimpleFIN.add_account(simplefin, bank,
        name: "Visa",
        balance: "-100",
        reversed: true
      )

    view = connect_partly(ctx)
    page = open(conn, "Visa")
    assert has_element?(page, "main .to-review")
    page |> element("button", "I don't owe it") |> render_click()
    assert page |> element("#balance") |> render() |> text() == "$100.00 in credit"
    refute has_element?(page, "main .to-review")

    late_purchase(ctx, account, "-5")
    go_on(ctx, view)
    assert card(conn, "Visa") == "Visa $105.00 in credit Credit card"

    page = open(conn, "Visa")
    page |> element("button", "I owe it") |> render_click()
    assert card(conn, "Visa") == "Visa $105.00 owed Credit card"
  end

  test "the User says an unsure direction is right", ctx do
    StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Visa", balance: "100")
    connect(ctx)
    page = open(ctx.conn, "Visa")
    page |> element("button", "I owe it") |> render_click()
    assert card(ctx.conn, "Visa") == "Visa $100.00 owed Credit card"
  end

  test "a sync keeps the User's kind, name and group", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank, name: "Everyday 1", balance: "-100")
    StandInSimpleFIN.add_account(simplefin, bank, name: "Everyday 2")
    view = connect_partly(ctx)
    assert card(conn, "Everyday 1") =~ "Credit card To Review"

    {:ok, page, _} =
      change(conn, "Everyday 1",
        chosen_name: " Groceries ",
        group: "Household",
        chosen_kind: "checking"
      )

    assert render(page) =~ "Your bank calls it Everyday 1"
    late_purchase(ctx, account, "-5")
    go_on(ctx, view)

    assert card(conn, "Groceries") == "Groceries −$105.00 Checking"
    assert card(conn, "Everyday 1") == nil
    {:ok, overview, _} = live(conn, "/")
    assert overview |> element("#accounts section", "Groceries") |> render() =~ "Household"
    refute overview |> element("#accounts section", "Everyday 2") |> render() =~ "Household"
    {:ok, _, html} = live(conn, "/transactions")
    assert text(html) =~ ", Groceries To ReviewOther −$5.00"
  end

  test "saving an unsure guess as it is takes the mark away", ctx do
    StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Everyday")
    connect(ctx)
    assert card(ctx.conn, "Everyday") == "Everyday $0.00 Checking To Review"
    change(ctx.conn, "Everyday", %{})
    assert card(ctx.conn, "Everyday") == "Everyday $0.00 Checking"
  end

  test "a Manual Account has the kind its User says, and can be renamed too", %{conn: conn} do
    add_account(conn, name: "Shop card", starting_balance: "-40", chosen_kind: "card")
    assert card(conn, "Shop card") == "Shop card $40.00 owed Credit card"
    add_account(conn, name: "Wallet", starting_balance: "5")
    assert card(conn, "Wallet") == "Wallet $5.00"

    {:ok, page, _} = change(conn, "Wallet", chosen_name: "Purse", group: "Cash")
    refute render(page) =~ "Your bank calls it"
    assert card(conn, "Purse") == "Purse $5.00"
  end

  test "an Account can't lose its name, nor be changed by anyone else", ctx do
    account = add_account(ctx.conn, name: "Wallet")
    {:ok, view, _} = live(ctx.conn, account <> "/edit")

    assert view |> form("#account", account: %{chosen_name: " "}) |> render_submit() =~
             "Fill this in"

    ben = sign_in(ctx.app, "ben")
    assert_error_sent(404, fn -> get(ben, account <> "/edit") end)
  end
end
