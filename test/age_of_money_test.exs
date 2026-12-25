defmodule Spending.AgeOfMoneyTest do
  @moduledoc "How long money stays with a User before it is spent, and what the page says of it."
  use SpendingWeb.AppCase, async: true
  import SpendingWeb.ReportsCase, only: [texts: 2]

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{app: app, conn: sign_in(app, "ana")}
  end

  # Under a name of its own, so that it is no refund
  defp come(conn, account, amount, date) do
    fields = [description: "Pay", amount: amount, date: date, direction: "credit"]
    add_transaction(conn, account, fields)
  end

  defp go(conn, account, amount, date),
    do: add_transaction(conn, account, description: "Shop", amount: amount, date: date)

  defp page(conn, year \\ 2026) do
    {:ok, view, _} = live(conn, "/year-in-review?year=#{year}")
    view
  end

  defp age(conn, year \\ 2026), do: texts(page(conn, year), ".age .amount")

  defp kind(conn, account, kind) do
    {:ok, view, _} = live(conn, account <> "/edit")
    view |> form("#account", account: %{chosen_kind: kind}) |> render_submit()
  end

  test "the oldest money is spent first, and larger amounts count for more", %{conn: conn} do
    account = add_account(conn)
    for month <- 4..6, do: come(conn, account, "1000", "2026-0#{month}-01")
    # Money of April 1, 49 days old, then of May 1, 40 days old
    go(conn, account, "1000", "2026-05-20")
    go(conn, account, "500", "2026-06-10")
    # (1000 * 49 + 500 * 40) / 1500
    assert age(conn) == ["46 days"]
  end

  test "it is explained, with the Accounts it counts", %{conn: conn} do
    account = add_account(conn, name: "Purse")
    come(conn, account, "100", "2026-05-01")
    go(conn, account, "100", "2026-06-01")
    [text] = texts(page(conn), ".age")
    assert text =~ "The money that came in first is spent first."
    assert text =~ "everything spent in 30 days"
    assert text =~ "these Accounts: Purse."
    assert text =~ "31 days"
  end

  test "what was there before is as old as the first Transaction, at least", %{conn: conn} do
    account = add_account(conn, starting_balance: "300")
    go(conn, account, "100", "2026-05-01")
    go(conn, account, "100", "2026-06-10")
    assert age(conn) == ["At least 40 days"]
  end

  test "what is spent before money comes is 0 days old, and paid for by the next", ctx do
    account = add_account(ctx.conn)
    go(ctx.conn, account, "100", "2026-04-20")
    come(ctx.conn, account, "150", "2026-05-01")
    # 50 are of May 1, 31 days old, and 50 are nobody's yet.
    go(ctx.conn, account, "100", "2026-06-01")
    assert age(ctx.conn) == ["16 days"]
  end

  test "money moved to a card isn't spent, and to a loan it is", %{conn: conn} do
    [checking, card, loan] = for name <- ~w(Checking Card Loan), do: add_account(conn, name: name)
    come(conn, checking, "1000", "2026-05-01")
    go(conn, card, "200", "2026-05-31")
    go(conn, checking, "200", "2026-06-10")
    come(conn, card, "200", "2026-06-11")
    assert age(conn) == ["30 days"]

    # 200 spent 30 days old, and 600 paid off 41 days old
    kind(conn, loan, "loan")
    go(conn, checking, "600", "2026-06-11")
    come(conn, loan, "600", "2026-06-11")
    assert age(conn) == ["38 days"]
  end

  test "it is that of the end of a year, beside the one a year earlier", %{conn: conn} do
    account = add_account(conn)

    for {came, went} <- [
          {"2024-12-01", "2024-12-11"},
          {"2025-12-01", "2025-12-21"},
          {"2026-05-30", "2026-06-01"}
        ] do
      come(conn, account, "100", came)
      go(conn, account, "100", went)
    end

    assert age(conn, 2025) == ["20 days"]
    # On December 31 of 2024 there were 30 days of Transactions, but none on June 15 of 2025.
    assert texts(page(conn, 2025), ".age .before") == ["A year earlier, on Dec 31, 2024: 10 days"]
    assert age(conn) == ["2 days"]
    assert texts(page(conn), ".age .before") == []
  end

  test "there is none with less than 30 days, or for loans alone", %{conn: conn} do
    account = add_account(conn, starting_balance: "100")
    go(conn, account, "5", "2026-05-18")
    assert age(conn) == []
    assert hd(texts(page(conn), ".age")) =~ "It takes 30 days of Transactions"
    kind(conn, account, "loan")
    assert texts(page(conn), ".age") == []
  end

  test "what a Deleted User left is not the money of who sees it", %{app: app, conn: conn} do
    account = add_account(conn, name: "Purse")
    come(conn, account, "100", "2026-05-01")
    go(conn, account, "100", "2026-06-01")
    ben = sign_in(app, "ben")
    joint = add_account(ben, name: "Joint")
    come(ben, joint, "900", "2026-01-01")
    go(ben, joint, "900", "2026-06-01")
    share(ben, joint, "ana")
    {:ok, view, _} = live(conn, joint)
    view |> element("button", "Count it in my totals") |> render_click()
    assert age(conn) == ["139 days"]

    sub = StandInHub.sub(app.hub, "ben")
    StandInHub.delete_user(app.hub, sub)
    assert send_notice(app, %{subject: sub}).status == 204
    assert age(conn) == ["31 days"]
    refute hd(texts(page(conn), ".age")) =~ "Joint"
  end
end
