defmodule Spending.LoansTest do
  @moduledoc "When a loan is paid off, by its interest rate and what is paid each month."
  use SpendingWeb.SyncCase, async: true

  defp choose(conn, path, fields) do
    {:ok, view, _} = live(conn, path <> "/edit")
    # What a loan needs is there once it is one.
    view |> form("#account", account: %{chosen_kind: "loan"}) |> render_change()
    view |> form("#account", account: fields) |> render_submit()
  end

  defp payoff(conn, path) do
    {:ok, view, _} = live(conn, path)

    view
    |> element("#payoff")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  test "with a rate and a payment it shows the day", %{conn: conn} do
    loan = add_account(conn, name: "Car loan", chosen_kind: "loan", starting_balance: "-10000")
    assert payoff(conn, loan) =~ "add its interest rate"

    # 10,000 at 6% takes ln(1 / (1 - 0.005 * 10,000 / 500)) / ln(1.005) = 21.1 payments of 500.
    choose(conn, loan, interest_rate_text: "6", monthly_payment_text: "500")
    assert payoff(conn, loan) =~ "Paid off around Apr 15, 2028"
    assert payoff(conn, loan) =~ "6% interest a year. You pay $500.00 a month."

    choose(conn, loan, interest_rate_text: "0", monthly_payment_text: "500")
    assert payoff(conn, loan) =~ "Paid off around Feb 15, 2028"

    choose(conn, loan, interest_rate_text: "6", monthly_payment_text: "50")
    assert payoff(conn, loan) =~ "never ends"

    choose(conn, loan, interest_rate_text: "6", monthly_payment_text: "")
    assert payoff(conn, loan) =~ "add what you pay each month"

    choose(conn, loan, interest_rate_text: "", monthly_payment_text: "")
    assert payoff(conn, loan) =~ "add its interest rate"
  end

  test "else it goes by what was paid lately, which a sync brings", ctx do
    loan = [name: "Mortgage", balance: "-11600"]
    loan = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, loan)

    for {day, amount} <- [
          # Two in a month count together, and this month isn't over.
          {~D[2026-03-05], "250"},
          {~D[2026-03-19], "250"},
          {~D[2026-04-05], "500"},
          {~D[2026-05-05], "500"},
          {~D[2026-05-20], "-50"},
          {~D[2026-06-05], "150"}
        ],
        do: StandInSimpleFIN.add_transaction(ctx.simplefin, loan, on: day, amount: amount)

    connect(ctx)
    {:ok, view, _} = live(ctx.conn, "/")
    html = view |> element("#accounts a", "Mortgage") |> render()
    [path] = html |> LazyHTML.from_fragment() |> LazyHTML.attribute("href")
    choose(ctx.conn, path, interest_rate_text: "6")
    assert payoff(ctx.conn, path) =~ "Paid off around Apr 15, 2028"
    assert payoff(ctx.conn, path) =~ "Going by your last payments, you pay $500.00 a month."

    sync_after(ctx, hour: 6)
    assert payoff(ctx.conn, path) =~ "Paid off around Apr 15, 2028"
  end

  test "one that is paid off says so", %{conn: conn} do
    loan = add_account(conn, name: "Car loan", chosen_kind: "loan")
    choose(conn, loan, interest_rate_text: "6.125 %")
    assert payoff(conn, loan) =~ "You owe nothing on it."
  end

  test "a rate or a payment that makes no sense is refused", %{conn: conn} do
    loan = add_account(conn, name: "Car loan", chosen_kind: "loan", starting_balance: "-10")

    for rate <- ["six", "-1", "100", "1.23456"],
        do: assert(choose(conn, loan, interest_rate_text: rate) =~ "Write a rate like 6.25")

    for {payment, error} <- [{"0", "above zero"}, {"-5", "Write an amount like"}],
        do: assert(choose(conn, loan, monthly_payment_text: payment) =~ error)
  end
end
