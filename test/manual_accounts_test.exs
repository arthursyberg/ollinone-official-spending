defmodule Spending.ManualAccountsTest do
  @moduledoc "Accounts kept by hand, their Transactions and balances."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    %{app: app, conn: sign_in(app, "ana")}
  end

  defp balance(conn, account) do
    {:ok, view, _} = live(conn, account)
    view |> element("#balance") |> render() |> text()
  end

  # What each row of the list says, in order.
  defp rows(conn, path) do
    {:ok, view, _} = live(conn, path)
    rows(view)
  end

  defp rows(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query("#transactions li")
    |> Enum.map(&(&1 |> LazyHTML.text() |> squish()))
  end

  defp text(html), do: html |> LazyHTML.from_fragment() |> LazyHTML.text() |> squish()
  defp squish(text), do: text |> String.split() |> Enum.join(" ")

  defp open_row(conn, account, description) do
    {:ok, view, _} = live(conn, account)
    result = view |> element("#transactions a", description) |> render_click()
    {:ok, form, _} = follow_redirect(result, conn)
    form
  end

  test "a User adds one with what is in it now", %{conn: conn} do
    account = add_account(conn, name: "Cash wallet", starting_balance: "85.10")
    {:ok, _, html} = live(conn, account)
    assert html =~ "Cash wallet"
    assert balance(conn, account) == "$85.10"
  end

  test "the balance follows its Transactions as they are added, changed and deleted",
       %{conn: conn} do
    account = add_account(conn, starting_balance: "100")
    add_transaction(conn, account, description: "Corner Market", amount: "30.25")
    add_transaction(conn, account, description: "Birthday", amount: "20", direction: "credit")
    assert balance(conn, account) == "$89.75"

    form = open_row(conn, account, "Corner Market")
    # It opens as it was written.
    html = render(form)
    assert html =~ ~s(value="30.25")
    assert html =~ ~s(value="Corner Market")

    form
    |> form("#transaction",
      transaction: %{amount_text: "40.00", description: "Market", date: "2026-06-01"}
    )
    |> render_submit()

    assert balance(conn, account) == "$80.00"

    assert rows(conn, account) == [
             "Birthday Jun 15, 2026 To ReviewOther +$20.00",
             "Market Jun 1, 2026 To ReviewGroceries −$40.00"
           ]

    form = open_row(conn, account, "Birthday")
    form |> form("#transaction", transaction: %{direction: "debit"}) |> render_submit()
    assert balance(conn, account) == "$40.00"

    form = open_row(conn, account, "Birthday")
    form |> element("button", "Delete") |> render_click()
    assert balance(conn, account) == "$60.00"
    assert rows(conn, account) == ["Market Jun 1, 2026 To ReviewGroceries −$40.00"]
  end

  test "one list shows every Account's Transactions, newest first", %{conn: conn} do
    wallet = add_account(conn, name: "Wallet")
    bank = add_account(conn, name: "Village bank", currency: "EUR")
    add_transaction(conn, wallet, description: "Coffee", amount: "4", date: "2026-06-10")
    add_transaction(conn, bank, description: "Rent", amount: "500", date: "2026-06-12")
    add_transaction(conn, wallet, description: "Bread", amount: "3", date: "2026-06-14")

    assert rows(conn, "/transactions") == [
             "Bread Jun 14, 2026, Wallet To ReviewOther −$3.00",
             "Rent Jun 12, 2026, Village bank To ReviewRent or mortgage −€500.00",
             "Coffee Jun 10, 2026, Wallet To ReviewCoffee −$4.00"
           ]

    {:ok, view, _} = live(conn, "/transactions")
    assert view |> element("#accounts a", "Wallet") |> render() |> text() == "Wallet −$7.00"
    assert view |> element("#accounts a", "Village") |> render() |> text() =~ "−€500.00"
  end

  test "a long list opens in parts", %{app: app, conn: conn} do
    # One by hand, and the others from a bank, as typing them all takes long.
    add_transaction(conn, add_account(conn), description: "By hand", amount: "1")
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank)

    for n <- 1..100,
        do: StandInSimpleFIN.add_transaction(app.simplefin, account, description: "No. #{n}")

    connect_simplefin(conn, StandInSimpleFIN.setup_token(app.simplefin))

    {:ok, view, _} = live(conn, "/transactions")
    assert length(rows(view)) == 100
    view |> element("button", "Show more") |> render_click()
    assert length(rows(view)) == 101
    refute has_element?(view, "button", "Show more")
  end

  test "amounts are exact, however large or many", %{conn: conn} do
    account = add_account(conn, starting_balance: "999999999999.99")
    for _ <- 1..3, do: add_transaction(conn, account, amount: "0.10", direction: "credit")
    assert balance(conn, account) == "$1,000,000,000,000.29"
  end

  test "amounts have the decimals of the Account's currency", %{conn: conn} do
    yen = add_account(conn, currency: "JPY", starting_balance: "1,200")
    dinar = add_account(conn, currency: "KWD", starting_balance: "-1.5")
    assert balance(conn, yen) == "¥1,200"
    assert balance(conn, dinar) == "−KWD\u00A01.500"

    add_transaction(conn, dinar, amount: "0.125")
    assert balance(conn, dinar) == "−KWD\u00A01.625"

    assert refused(conn, yen, amount_text: "10.5") =~ "JPY has no decimals"
    assert refused(conn, dinar, amount_text: "0.1255") =~ "KWD has at most 3 decimals"
    assert rows(conn, yen) == []
  end

  test "an amount that isn't clear is refused, and says why", %{conn: conn} do
    account = add_account(conn)

    for amount <-
          ~w(abc NaN Infinity 1e5 12,50 1,23,456 1.2.3 -5 0 0.00 .) ++
            [String.duplicate("9", 13)] do
      assert refused(conn, account, amount_text: amount) =~ "aria-invalid", amount
    end

    assert refused(conn, account, amount_text: "") =~ "Fill this in"
    assert refused(conn, account, description: " ") =~ "Fill this in"
    assert refused(conn, account, date: "") =~ "Fill this in"
    assert refused(conn, account, date: "0026-06-01") =~ "Check the year"
    assert rows(conn, account) == []
  end

  test "an Account needs a name and a real currency", %{conn: conn} do
    {:ok, view, _} = live(conn, "/accounts/new")
    form = form(view, "#account", account: %{name: "", starting_balance_text: "x"})
    html = render_submit(form)
    assert html =~ "Fill this in"
    assert html =~ "Write an amount like 1234.50"

    assert render_submit(view, "save", %{"account" => %{"name" => "A", "currency" => "XXQ"}}) =~
             "Choose one from the list"
  end

  test "a new Transaction starts on today's date where the User is", %{app: app, conn: conn} do
    account = add_account(conn)
    TestClock.set(app.clock, ~U[2026-06-16 02:00:00.000000Z])

    date = fn conn ->
      {:ok, view, _} = live(conn, account <> "/transactions/new")
      view |> element("#transaction_date") |> render()
    end

    assert date.(conn) =~ "2026-06-16"
    change_time_zone(conn, "America/Los_Angeles")
    assert date.(conn) =~ "2026-06-15"
    change_time_zone(conn, "Asia/Tokyo")
    assert date.(conn) =~ "2026-06-16"
  end

  test "the Overview leads to them", %{conn: conn} do
    {:ok, _, html} = live(conn, "/")
    assert html =~ "There is no money to show yet"
    add_account(conn, name: "Cash wallet", starting_balance: "5")
    {:ok, view, html} = live(conn, "/")
    refute html =~ "There is no money to show yet"
    assert view |> element("#accounts a", "Cash wallet") |> render() =~ "$5.00"
  end

  test "they are still there after a restart", %{app: app, conn: conn} do
    account = add_account(conn, starting_balance: "7")
    stop_spending(app)
    app = start_spending(database: app.database, hub: app.hub)
    assert balance(sign_in(app, "ana"), account) == "$7.00"
  end

  defp refused(conn, account, fields) do
    {:ok, view, _} = live(conn, account <> "/transactions/new")
    fields = Map.merge(%{description: "Test", amount_text: "1"}, Map.new(fields))
    view |> form("#transaction", transaction: fields) |> render_submit()
  end
end
