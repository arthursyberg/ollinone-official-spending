defmodule Spending.NetWorthTest do
  @moduledoc "What a User owns minus what they owe, over time, by currency, and what they typed a value for."
  use SpendingWeb.SyncCase, async: true

  defp open(conn, path \\ "/net-worth") do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp all(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  # By currency: what it is now, what is owned and owed.
  defp worths(conn) do
    for panel <- conn |> open() |> all(".net-worth"), into: %{} do
      [currency] = LazyHTML.attribute(panel, "data-currency")
      {currency, for(a <- LazyHTML.query(panel, "p .amount"), do: text(a))}
    end
  end

  # The chart's text form, the newest first
  defp history(conn, currency \\ "USD") do
    for row <- conn |> open() |> all(".net-worth[data-currency=#{currency}] tbody tr"),
        do: {row |> LazyHTML.query("th") |> text(), row |> LazyHTML.query("td") |> text()}
  end

  defp add_possession(conn, fields) do
    view = open(conn, "/possessions/new")
    fields = Map.merge(%{name: "Home"}, Map.new(fields))

    {:error, {:live_redirect, _}} =
      view |> form("#possession", possession: fields) |> render_submit()

    conn
    |> open()
    |> all("#possessions a")
    |> Enum.find(&(text(&1) =~ fields.name))
    |> LazyHTML.attribute("href")
    |> hd()
  end

  defp update_value(conn, path, fields),
    do: conn |> open(path) |> form("#value", value: fields) |> render_submit()

  test "every sync records what each bank says, from the day of connecting", ctx do
    card = [name: "Credit Card", balance: "-30", reversed: true]
    card = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, card)
    buy(ctx, "Old", amount: "-5", on: ~D[2026-05-01])
    connect(ctx)
    assert worths(ctx.conn) == %{"USD" => ["$65.00", "$95.00", "$30.00"]}
    assert shown(ctx.conn, "/net-worth") =~ "Its history starts today."

    buy(ctx, "Coffee", amount: "-4")
    sync_after(ctx, day: 1)
    sync_now(ctx)
    TestClock.advance(ctx.app.clock, day: 1)
    StandInSimpleFIN.add_transaction(ctx.simplefin, card, amount: "-20")
    sync_now(ctx)

    history = [
      {"Jun 17, 2026", "$41.00"},
      {"Jun 16, 2026", "$61.00"},
      {"Jun 15, 2026", "$65.00"}
    ]

    assert history(ctx.conn) == history
    # Again changes nothing.
    sync_now(ctx)
    assert history(ctx.conn) == history
    assert worths(ctx.conn) == %{"USD" => ["$41.00", "$91.00", "$50.00"]}
  end

  test "a day ends at the User's own midnight", ctx do
    change_time_zone(ctx.conn, "Pacific/Auckland")
    connect(ctx)
    # From 9 in the evening there to 1 in the morning
    TestClock.advance(ctx.app.clock, hour: 4)
    buy(ctx, "Coffee", amount: "-4")
    sync_now(ctx)
    assert history(ctx.conn) == [{"Jun 16, 2026", "$96.00"}, {"Jun 15, 2026", "$100.00"}]
  end

  test "what was already recorded turns around when the User says it is owed", ctx do
    StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, name: "Visa")
    connect(ctx)
    assert %{"USD" => ["−$100.00" | _]} = worths(ctx.conn)
    TestClock.advance(ctx.app.clock, day: 1)
    sync_now(ctx)
    [path] = ctx.conn |> open("/") |> all("#accounts a") |> LazyHTML.attribute("href")
    ctx.conn |> open(path) |> element("button", "I don't owe it") |> render_click()
    assert history(ctx.conn) == [{"Jun 16, 2026", "$100.00"}, {"Jun 15, 2026", "$100.00"}]
  end

  test "disconnecting keeps the history, and it goes on when the Account comes back", ctx do
    buy(ctx, "Paycheck", amount: "50", on: ~D[2026-06-10])
    buy(ctx, "Bookshop", amount: "-7", on: ~D[2026-06-11])
    connect(ctx)
    TestClock.advance(ctx.app.clock, day: 1)
    [path] = ctx.conn |> open("/connections") |> all("a.delete") |> LazyHTML.attribute("href")
    ctx.conn |> open(path) |> element("button", "Disconnect") |> render_click()
    TestClock.advance(ctx.app.clock, day: 1)
    assert [{"Jun 17, 2026", "$143.00"}, _, {"Jun 15, 2026", "$143.00"}] = history(ctx.conn)

    id = StandInSimpleFIN.renew_ids(ctx.simplefin, ctx.account)
    buy(%{ctx | account: id}, "Coffee", amount: "-4")
    connect(ctx)

    assert history(ctx.conn) == [
             {"Jun 17, 2026", "$139.00"},
             {"Jun 16, 2026", "$143.00"},
             {"Jun 15, 2026", "$143.00"}
           ]
  end

  test "currencies are never added up", ctx do
    for {currency, balance} <- [{"EUR", "20"}, {"https://bank.test/miles", "1200"}] do
      fields = [name: currency, currency: currency, balance: balance]
      StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, fields)
    end

    add_possession(ctx.conn, currency: "EUR", amount_text: "3000", name: "Boat")
    connect(ctx)

    assert worths(ctx.conn) == %{
             "USD" => ["$100.00", "$100.00", "$0.00"],
             "EUR" => ["€3,020.00", "€3,020.00", "€0.00"],
             "https://bank.test/miles" => [
               "miles\u00A01,200.00",
               "miles\u00A01,200.00",
               "miles\u00A00.00"
             ]
           }

    assert shown(ctx.conn, "/net-worth") =~ "Net Worth in miles"
  end

  test "a Manual Account counts from its first Transaction", ctx do
    account = add_account(ctx.conn, starting_balance: "100")
    add_transaction(ctx.conn, account, amount: "30", date: "2026-06-13")
    add_transaction(ctx.conn, account, amount: "5", direction: "credit", date: "2026-06-15")

    assert history(ctx.conn) == [
             {"Jun 15, 2026", "$75.00"},
             {"Jun 14, 2026", "$70.00"},
             {"Jun 13, 2026", "$70.00"}
           ]
  end

  test "a day leads to the Transactions behind it", ctx do
    account = add_account(ctx.conn, starting_balance: "100")
    add_transaction(ctx.conn, account, description: "Early", date: "2026-06-13")
    add_transaction(ctx.conn, account, description: "Late", date: "2026-06-15")
    view = open(ctx.conn)

    {:ok, list, _} =
      view
      |> element("tbody a", "Jun 15, 2026")
      |> render_click()
      |> follow_redirect(ctx.conn)

    html = list |> element("#transactions") |> render()
    assert html =~ "Late"
    refute html =~ "Early"
  end

  test "homes and cars have values that the User types and updates", ctx do
    home = add_possession(ctx.conn, amount_text: "400000", date: "2026-06-12")
    add_possession(ctx.conn, name: "Car", amount_text: "9,500.50", date: "2026-06-14")
    assert worths(ctx.conn)["USD"] == ["$409,500.50", "$409,500.50", "$0.00"]

    update_value(ctx.conn, home, amount_text: "410000")
    assert ctx.conn |> open(home) |> element("#worth") |> render() =~ "$410,000.00"

    assert history(ctx.conn) == [
             {"Jun 15, 2026", "$419,500.50"},
             {"Jun 14, 2026", "$409,500.50"},
             {"Jun 13, 2026", "$400,000.00"},
             {"Jun 12, 2026", "$400,000.00"}
           ]

    # The same day again is a correction.
    update_value(ctx.conn, home, amount_text: "420000")
    view = open(ctx.conn, home)
    assert Enum.count(all(view, "#values li")) == 2

    view |> element("[aria-label='Remove the value since Jun 15, 2026']") |> render_click()
    assert Enum.count(all(view, "#values li")) == 1
    refute has_element?(view, "#values button")
    assert view |> element("#worth") |> render() =~ "$400,000.00"

    view |> form("#possession", possession: %{name: "Cabin"}) |> render_submit()
    assert shown(ctx.conn, "/net-worth") =~ "Cabin Since Jun 12, 2026 $400,000.00"

    {:error, {:live_redirect, _}} = view |> element("button", "Delete") |> render_click()
    assert worths(ctx.conn)["USD"] == ["$9,500.50", "$9,500.50", "$0.00"]
  end

  test "a value that makes no sense is refused", ctx do
    view = open(ctx.conn, "/possessions/new")

    for {fields, error} <- [
          {%{name: " "}, "Fill this in"},
          {%{amount_text: "-5"}, "Write an amount like"},
          {%{amount_text: "5", date: "2026-06-16"}, "This day is still to come"},
          {%{amount_text: "5", date: "0026-06-16"}, "Check the year"},
          {%{amount_text: "5", date: ""}, "Fill this in"}
        ] do
      fields = Map.merge(%{name: "Home"}, fields)
      assert view |> form("#possession", possession: fields) |> render_submit() =~ error
    end

    assert shown(ctx.conn, "/net-worth") =~ "There is no money to show yet."
  end

  test "a long history has fewer points, and always today's", ctx do
    add_possession(ctx.conn, amount_text: "1000", date: "2020-01-31")
    rows = history(ctx.conn)
    assert hd(rows) == {"Jun 15, 2026", "$1,000.00"}
    assert {"May 15, 2026", _} = Enum.at(rows, 1)
    assert length(rows) == 77
  end

  test "nobody else sees any of it", ctx do
    connect(ctx)
    home = add_possession(ctx.conn, name: "Secret cabin", amount_text: "1")
    ben = sign_in(ctx.app, "ben")
    assert worths(ben) == %{}
    refute shown(ben, "/net-worth") =~ "Secret cabin"
    assert_error_sent(404, fn -> get(ben, home) end)
    assert_error_sent(404, fn -> get(ben, "/possessions/not-an-id") end)

    bens = add_possession(ben, name: "Tent", amount_text: "2")
    [_, value] = Regex.run(~r/phx-value-id="([^"]+)"/, two_values(ctx.conn, home))
    ben |> open(bens) |> render_click("remove-value", %{"id" => value})
    assert ctx.conn |> open(home) |> all("#values li") |> Enum.count() == 2
  end

  describe "an Account that is shared" do
    setup ctx do
      ben = sign_in(ctx.app, "ben")
      add_account(ben, name: "Tin", starting_balance: "1")
      Map.put(ctx, :ben, ben)
    end

    defp count_in(conn, path),
      do: conn |> open(path) |> element("button", "Count it in my totals") |> render_click()

    test "is in the Net Worth of who counts it, from the day it was shared", ctx do
      joint = add_account(ctx.conn, name: "Joint", starting_balance: "100")
      add_transaction(ctx.conn, joint, amount: "30", date: "2026-06-10")
      TestClock.advance(ctx.app.clock, day: 2)
      share(ctx.conn, joint, "ben")
      assert worths(ctx.ben)["USD"] == ["$1.00", "$1.00", "$0.00"]

      count_in(ctx.ben, joint)
      assert worths(ctx.ben)["USD"] == ["$71.00", "$71.00", "$0.00"]
      TestClock.advance(ctx.app.clock, day: 1)
      add_transaction(ctx.conn, joint, amount: "5", date: "2026-06-18")

      assert history(ctx.ben) == [
               {"Jun 18, 2026", "$66.00"},
               {"Jun 17, 2026", "$71.00"},
               {"Jun 16, 2026", "$1.00"},
               {"Jun 15, 2026", "$1.00"}
             ]

      assert worths(ctx.conn)["USD"] == ["$65.00", "$65.00", "$0.00"]
      stop_sharing(ctx.conn, joint)
      assert worths(ctx.ben)["USD"] == ["$1.00", "$1.00", "$0.00"]
    end

    test "shows a viewer no change of its balance that they see no Transaction for", ctx do
      connect(ctx)
      [path] = ctx.conn |> open("/") |> all("#accounts a") |> LazyHTML.attribute("href")
      share(ctx.conn, path, "ben")
      count_in(ctx.ben, path)
      TestClock.advance(ctx.app.clock, day: 1)
      buy(ctx, "Coffee", amount: "-4", on: ~D[2026-06-16])
      StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, balance: "46")
      sync_now(ctx)

      assert history(ctx.conn) == [{"Jun 16, 2026", "$46.00"}, {"Jun 15, 2026", "$100.00"}]
      assert history(ctx.ben) == [{"Jun 16, 2026", "$47.00"}, {"Jun 15, 2026", "$51.00"}]
    end

    test "keeps what its owner typed about a loan to themselves", ctx do
      fields = [name: "Car loan", chosen_kind: "loan", starting_balance: "-500"]
      loan = add_account(ctx.conn, fields)
      rate = %{interest_rate_text: "6", monthly_payment_text: "50"}
      ctx.conn |> open(loan <> "/edit") |> form("#account", account: rate) |> render_submit()
      share(ctx.conn, loan, "ben")
      assert has_element?(open(ctx.conn, loan), "#payoff")
      refute has_element?(open(ctx.ben, loan), "#payoff")
    end
  end

  defp two_values(conn, path) do
    update_value(conn, path, amount_text: "3", date: "2026-06-01")
    conn |> open(path) |> render()
  end
end
