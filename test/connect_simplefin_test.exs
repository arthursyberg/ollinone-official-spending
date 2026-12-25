defmodule Spending.ConnectSimpleFINTest do
  @moduledoc "Connecting SimpleFIN with a setup token, and the first sync."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    %{app: app, simplefin: app.simplefin, bank: bank, conn: sign_in(app, "ana")}
  end

  defp days_ago(app, days),
    do: app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-days)

  defp shown(conn, path) do
    {:ok, _, html} = live(conn, path)
    text(html)
  end

  defp text(html) do
    html
    |> String.replace("<", " <")
    |> LazyHTML.from_document()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  defp refused(conn, token) do
    {:ok, view, _} = live(conn, "/connections")
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> has_element?(view, ".error") end)
    view |> element(".error") |> render() |> text()
  end

  test "the page says how to get a token, and leads there", %{conn: conn} do
    {:ok, overview, _} = live(conn, "/")

    {:ok, view, html} =
      overview |> element("a", "Connect SimpleFIN") |> render_click() |> follow_redirect(conn)

    assert html =~ "Make a new setup token"
    assert has_element?(view, ~s(a[href="https://bridge.simplefin.org/simplefin/create"]))
  end

  test "pasting a token brings in every Account, with its balance and Transactions", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    checking = StandInSimpleFIN.add_account(simplefin, bank, name: "Checking", balance: "1000")
    city = StandInSimpleFIN.add_bank(simplefin, "City Bank")
    StandInSimpleFIN.add_account(simplefin, city, name: "Euros", currency: "EUR", balance: "7.5")

    for {description, amount, days} <- [
          {"Corner Market", "-30.25", 3},
          {"Paycheck", "2000.00", 100}
        ] do
      fields = [description: description, amount: amount, on: days_ago(app, days)]
      StandInSimpleFIN.add_transaction(simplefin, checking, fields)
    end

    StandInSimpleFIN.add_transaction(simplefin, checking,
      description: "Coffee",
      amount: "-4",
      pending: true
    )

    # As it may be copied, with a line break in it.
    {start, rest} = simplefin |> StandInSimpleFIN.setup_token() |> String.split_at(20)
    view = connect_simplefin(conn, " #{start}\n#{rest} ")
    html = render(view)
    assert html =~ "All your history is in"
    assert html =~ "City Bank, Village Bank"
    assert html =~ "2 Accounts"
    assert html =~ "3 Transactions"

    accounts = shown(conn, "/")
    assert accounts =~ "Checking $2,969.75"
    assert accounts =~ "Euros €7.50"

    assert shown(conn, "/transactions") =~
             "Coffee Jun 15, 2026, Checking, Pending To Review Coffee −$4.00 " <>
               "Corner Market Jun 12, 2026, Checking To Review Groceries −$30.25 " <>
               "Paycheck Mar 7, 2026, Checking Paycheck +$2,000.00"

    assert StandInSimpleFIN.misuse(simplefin) == []
    assert length(StandInSimpleFIN.requests(simplefin, :claim)) == 1
  end

  test "history is walked back, at most 45 days at a time, until it runs out", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank)
    # Days on both sides of every edge, and a gap of over 45 days.
    days = Enum.concat([0..3, 43..46, 88..91, 180..182])

    for day <- days do
      fields = [description: "Day #{day}.", on: days_ago(app, day)]
      StandInSimpleFIN.add_transaction(simplefin, account, fields)
    end

    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin))
    list = shown(conn, "/transactions")
    for day <- days, do: assert(length(String.split(list, "Day #{day}. ")) == 2, "day #{day}")

    spans = spans(simplefin)
    assert Enum.all?(spans, fn {from, to} -> (to - from) in 1..(45 * 86_400) end)
    # Each starts where the one before ended.
    assert Enum.all?(Enum.zip(spans, tl(spans)), fn {{from, _}, {_, to}} -> from == to end)
    # The fifth is the last with anything in it, then three are empty.
    assert length(spans) == 8
    assert StandInSimpleFIN.misuse(simplefin) == []

    for request <- StandInSimpleFIN.requests(simplefin, :accounts),
        do: assert(%{"version" => "2", "pending" => "1"} = request.params)
  end

  test "it stops at a year, whatever the bank still has", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank)

    for day <- 10..500//30,
        do: StandInSimpleFIN.add_transaction(simplefin, account, on: days_ago(app, day))

    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin))
    {oldest, _} = List.last(spans(simplefin))
    assert DateTime.to_unix(TestClock.now(app.clock)) - oldest == 365 * 86_400
    assert StandInSimpleFIN.misuse(simplefin) == []
  end

  defp spans(simplefin) do
    for %{params: params} <- StandInSimpleFIN.requests(simplefin, :accounts),
        do: {String.to_integer(params["start-date"]), String.to_integer(params["end-date"])}
  end

  test "the page shows how far the first sync has come, while it works", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank)
    StandInSimpleFIN.add_transaction(simplefin, account, on: days_ago(app, 2))
    StandInSimpleFIN.add_transaction(simplefin, account, on: days_ago(app, 50))
    StandInSimpleFIN.hold(simplefin)

    {:ok, view, _} = live(conn, "/connections")
    token = StandInSimpleFIN.setup_token(simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> render(view) =~ "Bringing in your Accounts" end)
    assert has_element?(view, "progress")

    StandInSimpleFIN.release(simplefin, 1)
    until(fn -> render(view) =~ "back to May 2, 2026 so far" end)
    assert render(view) =~ "1 Transaction"
    # What is in can be used at once.
    assert shown(conn, "/") =~ "Checking"

    StandInSimpleFIN.release(simplefin)
    until(fn -> render(view) =~ "All your history is in" end)
    assert render(view) =~ "2 Transactions"
    refute has_element?(view, "progress")
  end

  test "a first sync cut short by a restart carries on where it was", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank)
    StandInSimpleFIN.add_transaction(simplefin, account, on: days_ago(app, 2))
    StandInSimpleFIN.add_transaction(simplefin, account, on: days_ago(app, 50))
    StandInSimpleFIN.hold(simplefin)
    StandInSimpleFIN.release(simplefin, 1)
    {:ok, view, _} = live(conn, "/connections")
    token = StandInSimpleFIN.setup_token(simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> render(view) =~ "so far" end)

    # The open page may go down with it.
    Process.flag(:trap_exit, true)
    stop_spending(app)
    StandInSimpleFIN.release(simplefin)
    app = start_spending(database: app.database, hub: app.hub, simplefin: simplefin)
    conn = sign_in(app, "ana")
    until(fn -> shown(conn, "/connections") =~ "All your history is in" end)
    assert shown(conn, "/connections") =~ "2 Transactions"
    # Only the first request may be made again, and only the one cut short is.
    starts = simplefin |> spans() |> Enum.map(&elem(&1, 0))
    assert Enum.count(starts, &(&1 == hd(starts))) == 1
  end

  test "a wrong token is told from a used one and a possibly stolen one", ctx do
    %{app: app, simplefin: simplefin, conn: conn} = ctx
    wrong = refused(conn, "not a token")
    assert wrong =~ "This isn't a SimpleFIN setup token"
    # This one is valid Base64, but of no text.
    assert refused(conn, "nonsense") == wrong

    token = StandInSimpleFIN.setup_token(simplefin)
    connect_simplefin(conn, token)
    used = refused(conn, token)
    assert used =~ "You have already connected with this token"
    assert length(StandInSimpleFIN.requests(simplefin, :claim)) == 1

    # Someone else can't tell who used it.
    stolen = refused(sign_in(app, "ben"), token)
    assert stolen =~ "someone else may have used it before you"
    assert stolen =~ "disable it at SimpleFIN"

    token = StandInSimpleFIN.setup_token(simplefin)
    StandInSimpleFIN.steal(simplefin, token)
    assert refused(conn, token) == stolen
  end

  test "a token for another host than SimpleFIN's is refused before any request", ctx do
    %{simplefin: simplefin, conn: conn} = ctx

    for url <- [
          simplefin.url <> "/simplefin/claim/x",
          "http://bridge.simplefin.org/simplefin/claim/x",
          "https://elsewhere.test/simplefin/claim/x",
          "https://bridge.simplefin.org.elsewhere.test/claim/x",
          "https://elsewhere.test/bridge.simplefin.org/claim/x",
          "https://notsimplefin.org/claim/x",
          "https://bridge.simplefin.org@elsewhere.test/claim/x",
          "https://someone:else@bridge.simplefin.org/claim/x",
          "https://bridge.simplefin.org:8443/claim/x",
          "https://127.0.0.1/claim/x",
          "file:///etc/passwd",
          "/simplefin/claim/x",
          ""
        ] do
      assert refused(conn, Base.encode64(url)) =~ "This isn't a SimpleFIN setup token", url
    end

    assert StandInSimpleFIN.requests(simplefin) == []
  end

  test "an access key for another host is never used", ctx do
    %{simplefin: simplefin, conn: conn} = ctx
    token = StandInSimpleFIN.setup_token(simplefin)
    StandInSimpleFIN.answer_next(simplefin, :claim, {200, "https://a:b@elsewhere.test/simplefin"})
    assert refused(conn, token) =~ "SimpleFIN gave no proper answer"
    assert StandInSimpleFIN.requests(simplefin, :accounts) == []
    refute shown(conn, "/connections") =~ "connected Jun"
  end

  test "a redirect is followed on the same host only", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx
    StandInSimpleFIN.add_account(simplefin, bank, name: "Checking")
    token = StandInSimpleFIN.setup_token(simplefin)
    claim = URI.parse(Base.decode64!(token))

    for url <- [
          "https://elsewhere.test#{claim.path}",
          "https://beta-bridge.simplefin.org#{claim.path}",
          "http://bridge.simplefin.org#{claim.path}",
          "//elsewhere.test#{claim.path}"
        ] do
      StandInSimpleFIN.answer_next(simplefin, :claim, {:redirect, url})
      assert refused(conn, token) =~ "SimpleFIN gave no proper answer", url
    end

    assert length(StandInSimpleFIN.requests(simplefin)) == 4

    StandInSimpleFIN.answer_next(simplefin, :claim, {:redirect, "#{claim}?again=1"})

    StandInSimpleFIN.answer_next(
      simplefin,
      :accounts,
      {:redirect, "/simplefin/accounts?version=2"}
    )

    connect_simplefin(conn, token)
    assert shown(conn, "/") =~ "Checking"

    for request <- StandInSimpleFIN.requests(simplefin),
        do: assert(request.host == "bridge.simplefin.org")
  end

  test "an endless redirect comes to an end", %{simplefin: simplefin, conn: conn} do
    token = StandInSimpleFIN.setup_token(simplefin)
    url = Base.decode64!(token)
    for _ <- 1..20, do: StandInSimpleFIN.answer_next(simplefin, :claim, {:redirect, url})
    assert refused(conn, token) =~ "SimpleFIN gave no proper answer"
  end

  test "a token isn't lost when SimpleFIN can't be reached", ctx do
    %{simplefin: simplefin, conn: conn} = ctx
    token = StandInSimpleFIN.setup_token(simplefin)

    for answer <- [:no_answer, {500, "oops"}] do
      StandInSimpleFIN.answer_next(simplefin, :claim, answer)
      assert refused(conn, token) =~ "SimpleFIN gave no proper answer"
    end

    connect_simplefin(conn, token)
  end

  test "a User can have several, and nobody else sees any of it", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    StandInSimpleFIN.add_account(simplefin, bank, name: "Village checking")
    city = StandInSimpleFIN.add_bank(simplefin, "City Bank")
    StandInSimpleFIN.add_account(simplefin, city, name: "City savings")
    ben = sign_in(app, "ben")
    {:ok, bens_page, _} = live(ben, "/connections")

    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin, banks: [bank]))
    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin, banks: [city]))

    {:ok, view, _} = live(conn, "/connections")
    assert length(connections(view)) == 2
    accounts = shown(conn, "/")
    assert accounts =~ "Village checking"
    assert accounts =~ "City savings"

    assert connections(bens_page) == []

    for path <- ["/", "/connections", "/transactions"] do
      page = shown(ben, path)
      refute page =~ "Village"
      refute page =~ "City"
    end

    {:ok, view, _} = live(conn, "/transactions")
    account = view |> element("#accounts a", "City") |> render() |> href()
    assert_error_sent(404, fn -> get(ben, account) end)
  end

  defp connections(view) do
    view
    |> render()
    |> LazyHTML.from_document()
    |> LazyHTML.query(".connection")
    |> Enum.to_list()
  end

  defp href(html),
    do: html |> LazyHTML.from_fragment() |> LazyHTML.attribute("href") |> hd()

  test "SimpleFIN's own words about a broken bank are shown, and the others come in", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx
    city = StandInSimpleFIN.add_bank(simplefin, "City Bank")
    StandInSimpleFIN.add_account(simplefin, city, name: "City savings")
    StandInSimpleFIN.break_bank(simplefin, bank, "Village Bank needs <b>you</b>")
    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin))

    assert shown(conn, "/connections") =~
             "SimpleFIN says about Village Bank: Village Bank needs <b>you</b>"

    assert shown(conn, "/") =~ "City savings"
  end

  test "an access key SimpleFIN no longer accepts is said to be so", ctx do
    %{simplefin: simplefin, conn: conn} = ctx
    StandInSimpleFIN.hold(simplefin)
    {:ok, view, _} = live(conn, "/connections")
    token = StandInSimpleFIN.setup_token(simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> render(view) =~ "Bringing in" end)
    StandInSimpleFIN.disable_keys(simplefin)
    StandInSimpleFIN.release(simplefin)
    until(fn -> render(view) =~ "SimpleFIN no longer accepts this connection" end)
    refute has_element?(view, "progress")
    assert length(StandInSimpleFIN.requests(simplefin, :accounts)) == 1
  end

  test "what makes no sense is left out, and the rest comes in", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx
    good = StandInSimpleFIN.add_account(simplefin, bank, name: "Good")
    StandInSimpleFIN.add_account(simplefin, bank, name: "Odd", balance: "1")
    StandInSimpleFIN.add_transaction(simplefin, good, description: "Fine", amount: "-1")
    StandInSimpleFIN.add_transaction(simplefin, good, description: "", amount: "-2")

    odd = fn set ->
      accounts =
        for account <- set.accounts do
          if account.name == "Odd",
            do: %{account | balance: "NaN"},
            else: %{
              account
              | transactions:
                  account.transactions ++
                    [%{id: "x", amount: "1e9", posted: 1, description: "Huge"}, "nonsense"]
            }
        end

      %{set | accounts: accounts}
    end

    for _ <- 1..9, do: StandInSimpleFIN.answer_next(simplefin, :accounts, odd)
    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin))
    {:ok, overview, _} = live(conn, "/")
    # An Alert there does name it.
    accounts = overview |> element("#accounts") |> render()
    assert accounts =~ "Good"
    refute accounts =~ "Odd"
    transactions = shown(conn, "/transactions")
    assert transactions =~ "Fine"
    assert transactions =~ "No description"
    refute transactions =~ "Huge"
    assert shown(conn, "/connections") =~ "something about Odd that Spending can't read"
  end

  test "texts from a bank are only text, and a currency's address only a name", ctx do
    %{simplefin: simplefin, bank: bank, conn: conn} = ctx

    account =
      StandInSimpleFIN.add_account(simplefin, bank,
        name: "<script>alert(1)</script>",
        currency: "https://elsewhere.test/miles",
        balance: "1200"
      )

    StandInSimpleFIN.add_transaction(simplefin, account,
      description: "Shop\u202E\u0000\n  <img src=x>",
      amount: "-10"
    )

    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin))
    {:ok, _, html} = live(conn, "/transactions")
    refute html =~ "<script>alert"
    refute html =~ "<img"
    assert text(html) =~ "Shop <img src=x>"
    assert text(html) =~ "miles\u00A01,190.00"
    assert Enum.all?(StandInSimpleFIN.requests(simplefin), &(&1.kind != :other))
  end

  test "what a bank says can't be changed", ctx do
    %{app: app, simplefin: simplefin, bank: bank, conn: conn} = ctx
    account = StandInSimpleFIN.add_account(simplefin, bank)
    fields = [description: "Rent", amount: "-500", on: days_ago(app, 1)]
    StandInSimpleFIN.add_transaction(simplefin, account, fields)
    connect_simplefin(conn, StandInSimpleFIN.setup_token(simplefin))

    {:ok, list, _} = live(conn, "/transactions")
    transaction = list |> element("#transactions a") |> render() |> href()
    {:ok, view, html} = live(conn, transaction)
    assert text(html) =~ "−$500.00"

    for field <- ["amount", "date", "description", "direction"],
        do: refute(has_element?(view, "[name*=#{field}]"))

    changed = %{
      "description" => "Mine",
      "amount_text" => "1",
      "direction" => "debit",
      "date" => "2026-06-01"
    }

    Process.flag(:trap_exit, true)
    catch_exit(render_submit(view, "save", %{"transaction" => changed}))
    {:ok, view, _} = live(conn, transaction)
    catch_exit(render_click(view, "delete"))

    assert shown(conn, "/transactions") =~
             "Rent Jun 14, 2026, Checking To Review Rent or mortgage −$500.00"

    account = list |> element("#accounts a") |> render() |> href()
    {:ok, view, html} = live(conn, account)
    assert html =~ "From SimpleFIN"
    refute has_element?(view, "a", "Add a Transaction")

    assert {403, _, html} =
             assert_error_sent(403, fn -> get(conn, account <> "/transactions/new") end)

    assert html =~ "but not change or delete it"
  end
end
