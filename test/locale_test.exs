defmodule Spending.LocaleTest do
  @moduledoc "Amounts, dates and times as the User's browser writes them, and read as they type them."
  use SpendingWeb.AppCase, async: true
  import SpendingWeb.PendingCase, only: [open: 2, query: 2, text: 1]

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 15:04:00.000000Z])
    %{app: app, conn: sign_in(app, "ana")}
  end

  defp as(conn, language), do: Plug.Conn.put_req_header(conn, "accept-language", language)

  # The first Transaction in the list: what is under its name, and its amount
  defp listed(conn) do
    list = once(conn, "/transactions")
    [row] = Enum.take(query(list, "#transactions li"), 1)
    {row |> LazyHTML.query("small") |> text(), row |> LazyHTML.query(".amount") |> text()}
  end

  test "amounts and dates follow the browser's language, and its second choice", %{conn: conn} do
    account = add_account(conn, name: "Cash")
    add_transaction(conn, account, description: "Car", amount: "1234567.5", date: "2026-03-05")

    for {language, day, amount} <- [
          {"en-US,en;q=0.9", "Mar 5, 2026, Cash", "−$1,234,567.50"},
          {"en-GB", "5 Mar 2026, Cash", "−US$1,234,567.50"},
          {"de-DE,de;q=0.9,en;q=0.8", "05.03.2026, Cash", "−1.234.567,50 $"},
          {"en-IN", "5 Mar 2026, Cash", "−$12,34,567.50"},
          {"ja", "2026/03/05, Cash", "−$1,234,567.50"},
          {"pl-PL", "5 mar 2026, Cash", "−1 234 567,50 USD"},
          # Not one there is, so the next in line, whatever their order
          {"xx-YY, fr;q=0.4, sv-SE;q=0.8", "5 mars 2026, Cash", "−1 234 567,50 US$"},
          {"*", "Mar 5, 2026, Cash", "−$1,234,567.50"},
          {";;,q=,-", "Mar 5, 2026, Cash", "−$1,234,567.50"}
        ] do
      {shown_day, shown} = conn |> as(language) |> listed()
      assert {language, shown_day} == {language, day}
      assert {language, String.replace(shown, "\u00A0", " ")} == {language, amount}
    end
  end

  test "a small amount has no marks in it where the language has none", %{conn: conn} do
    account = add_account(conn, name: "Cash")
    add_transaction(conn, account, amount: "1234.5")
    assert {_, "−1234,50\u00A0US$"} = conn |> as("es-ES") |> listed()
    assert {_, "−1.234,50\u00A0$"} = conn |> as("de") |> listed()
  end

  test "a User types amounts as they write them", %{conn: conn} do
    conn = as(conn, "de-DE")
    account = add_account(conn, name: "Cash", starting_balance: "1.000,5")
    assert conn |> once(account) |> query(".balance .amount") |> text() == "1.000,50\u00A0$"

    path = add_transaction(conn, account, amount: "1.234,56")
    view = open(conn, path)

    assert view |> query("[name='transaction[amount_text]']") |> LazyHTML.attribute("value") ==
             ["1234,56"]

    assert view
           |> form("#transaction", transaction: %{amount_text: "12.50"})
           |> render_submit() =~ "Write an amount like 1234,50"
  end

  test "a search by amount is the same in every language", %{conn: conn} do
    account = add_account(conn, name: "Cash")
    add_transaction(conn, account, description: "Dear", amount: "1234.5")
    add_transaction(conn, account, description: "Cheap", amount: "3")
    list = open(as(conn, "de"), "/transactions")
    list |> element("#find button", "More filters") |> render_click()
    list |> form("#search", filter: %{least: "1.234,5"}) |> render_change()
    path = assert_patch(list)
    assert path =~ "least=1234.5"
    least = fn view -> view |> query("[name='filter[least]']") |> LazyHTML.attribute("value") end
    assert least.(list) == ["1234,5"]
    assert list |> query("#transactions b:first-child") |> Enum.map(&text/1) |> hd() == "Dear"
    assert conn |> as("en-US") |> once(path) |> least.() == ["1234.5"]
    # By text, which is as they write it too
    list |> form("#search", filter: %{least: "", text: "1.234,50"}) |> render_change()
    assert query(list, "#transactions li") |> Enum.count() == 1
  end

  test "a week starts as it does where the User is", %{conn: conn} do
    account = add_account(conn, name: "Cash")

    for day <- ~w(2026-04-10 2026-05-10 2026-06-10),
        do: add_transaction(conn, account, description: "Rent", date: day)

    days = fn language ->
      for th <- conn |> as(language) |> once("/bills") |> query(".calendar th"), do: text(th)
    end

    assert days.("en-US") == ~w(Sun Mon Tue Wed Thu Fri Sat)
    assert days.("en-GB") == ~w(Mon Tue Wed Thu Fri Sat Sun)
    assert hd(days.("de")) == "Mo"
  end

  test "files for a spreadsheet are the same for everyone", %{conn: conn} do
    account = add_account(conn, name: "Cash")
    add_transaction(conn, account, amount: "1234.5", date: "2026-03-05")
    csv = &(conn |> as(&1) |> get("/transactions.csv") |> response(200))
    assert csv.("de") == csv.("en-US")
    assert csv.("de") =~ "-1234.50"
  end
end
