defmodule Spending.TransfersTest do
  @moduledoc "Transfers: which Debit became which Credit in another Account, and correcting that."
  use SpendingWeb.SyncCase, async: true

  setup ctx do
    card = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Card", balance: "0")
    %{checking: ctx, card: %{ctx | account: card}}
  end

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp rows(conn, path \\ "/transactions") do
    for row <- conn |> open(path) |> query("#transactions li") do
      %{
        name: row |> LazyHTML.query("a b") |> Enum.at(0) |> text(),
        categories: for(c <- LazyHTML.query(row, ".category"), do: text(c)),
        review: row |> LazyHTML.query(".to-review") |> Enum.any?(),
        path: row |> LazyHTML.query("a") |> LazyHTML.attribute("href") |> hd()
      }
    end
  end

  defp page(conn, name), do: Enum.find(rows(conn), &(&1.name == name)).path

  # The name on the other side, as the page of that one says.
  defp other(conn, name) do
    case conn |> open(page(conn, name)) |> query("#other-side a") |> Enum.to_list() do
      [link] -> text(link)
      [] -> nil
    end
  end

  defp click(conn, name, button) do
    view = open(conn, page(conn, name))
    view |> element("#transferred button", button) |> render_click()
  end

  defp link(conn, name, search) do
    view = open(conn, page(conn, name))
    view |> form("#transfer", transfer: %{search: search}) |> render_change()
    view |> element("#other-sides button") |> render_click()
  end

  defp undo(conn), do: conn |> open("/transactions") |> element("#undo") |> render_click()
  defp day(ctx, n), do: ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-n)

  test "a Debit and the Credit it became are linked by themselves, and named as moved", ctx do
    buy(ctx.checking, "Zorblax Autopay", amount: "-280", on: day(ctx, 9))
    buy(ctx.card, "Zorblax Thanks", amount: "280", on: day(ctx, 6))
    # A card may have it before the bank says so.
    buy(ctx.checking, "Late Autopay", amount: "-70", on: day(ctx, 2))
    buy(ctx.card, "Early Thanks", amount: "70.00", on: day(ctx, 4))
    connect(ctx)
    assert other(ctx.conn, "Zorblax Autopay") == "Zorblax Thanks"
    assert other(ctx.conn, "Zorblax Thanks") == "Zorblax Autopay"
    assert other(ctx.conn, "Late Autopay") == "Early Thanks"

    # There is no Category to be unsure of.
    for row <- rows(ctx.conn), do: assert(%{categories: ["Moved"], review: false} = row)
    assert rows(ctx.conn, "/review") == []
  end

  test "it is left alone unless only one pair fits", ctx do
    # Two that it could have become
    buy(ctx.checking, "First Autopay", amount: "-50", on: day(ctx, 3))
    buy(ctx.card, "First", amount: "50", on: day(ctx, 3))
    buy(ctx.card, "Second", amount: "50", on: day(ctx, 2))
    # Another amount, too long after it, too long before it, and in the same Account
    buy(ctx.checking, "Cent More", amount: "-40.01", on: day(ctx, 9))
    buy(ctx.card, "Cent Less", amount: "40", on: day(ctx, 9))
    buy(ctx.checking, "Long Ago", amount: "-30", on: day(ctx, 20))
    buy(ctx.card, "Much Later", amount: "30", on: day(ctx, 14))
    buy(ctx.checking, "Afterwards", amount: "-20", on: day(ctx, 5))
    buy(ctx.card, "Before", amount: "20", on: day(ctx, 9))
    buy(ctx.checking, "Same Out", amount: "-10", on: day(ctx, 9))
    buy(ctx.checking, "Same In", amount: "10", on: day(ctx, 9))
    # A paycheck
    buy(ctx.card, "Landlord", amount: "-900", on: day(ctx, 9))
    buy(ctx.checking, "Payroll Acme", amount: "900", on: day(ctx, 9))
    connect(ctx)

    for %{name: name, categories: categories} <- rows(ctx.conn) do
      assert other(ctx.conn, name) == nil, name
      refute "Moved" in categories, name
    end

    # A User decides, which leaves nothing else to fit.
    buy(ctx.checking, "Second Autopay", amount: "-50", on: day(ctx, 2))
    sync_now(ctx)
    assert other(ctx.conn, "Second Autopay") == nil
    link(ctx.conn, "First Autopay", "second")
    assert other(ctx.conn, "First Autopay") == "Second"
    assert other(ctx.conn, "Second Autopay") == "First"
  end

  test "one that made it unsure is deleted", %{conn: conn} do
    [wallet, jar] = for name <- ["Wallet", "Jar"], do: add_account(conn, name: name)
    add_transaction(conn, wallet, description: "Out", amount: "5")
    add_transaction(conn, jar, description: "In", amount: "5", direction: "credit")
    fields = [description: "In too", amount: "5", direction: "credit"]
    extra = add_transaction(conn, jar, fields)
    assert other(conn, "Out") == nil
    conn |> open(extra) |> element("button", "Delete") |> render_click()
    assert other(conn, "Out") == "In"
  end

  test "currencies differ, so only the User can say so", %{conn: conn} do
    wallet = add_account(conn, name: "Wallet")
    euros = add_account(conn, name: "Euros", currency: "EUR")
    add_transaction(conn, wallet, description: "Dollars out", amount: "5")
    add_transaction(conn, euros, description: "Euros in", amount: "5", direction: "credit")
    assert other(conn, "Dollars out") == nil
    refute conn |> open(page(conn, "Dollars out")) |> has_element?("#other-sides")
    link(conn, "Dollars out", "euros")
    assert other(conn, "Euros in") == "Dollars out"
  end

  test "a link is refused, made again, given back to Spending, and each is undone", ctx do
    buy(ctx.checking, "Autopay", amount: "-280", on: day(ctx, 9))
    buy(ctx.checking, "With Fee", amount: "-283", on: day(ctx, 9))
    buy(ctx.card, "Thanks", amount: "280", on: day(ctx, 8))
    connect(ctx)

    # From either side
    for name <- ["Autopay", "Thanks"] do
      click(ctx.conn, name, "It isn't a Transfer")
      sync_now(ctx)
      assert other(ctx.conn, "Autopay") == nil

      assert ctx.conn |> open(page(ctx.conn, name)) |> render() =~
               "You said that this is no Transfer"

      click(ctx.conn, name, "Let Spending choose")
      assert other(ctx.conn, "Autopay") == "Thanks"
      undo(ctx.conn)
      assert other(ctx.conn, "Autopay") == nil
      click(ctx.conn, name, "Let Spending choose")
    end

    # Of another amount, which only a User can tell, and from the Credit
    link(ctx.conn, "Thanks", "fee")
    sync_now(ctx)
    assert other(ctx.conn, "With Fee") == "Thanks"
    assert other(ctx.conn, "Autopay") == nil
    undo(ctx.conn)
    assert other(ctx.conn, "Autopay") == "Thanks"

    # The other Debit takes it over, and undoing that gives it back.
    link(ctx.conn, "Thanks", "fee")
    link(ctx.conn, "Autopay", "280")
    assert other(ctx.conn, "Thanks") == "Autopay"
    assert other(ctx.conn, "With Fee") == nil
    undo(ctx.conn)
    assert other(ctx.conn, "Thanks") == "With Fee"

    # Linking takes back that it was none.
    click(ctx.conn, "Thanks", "It isn't a Transfer")
    link(ctx.conn, "Autopay", "thanks")
    assert other(ctx.conn, "Thanks") == "Autopay"
  end

  test "a refund is no Transfer, and a Transfer no refund", ctx do
    buy(ctx.card, "Zorblax Store", amount: "-30", on: day(ctx, 9))
    buy(ctx.card, "Zorblax Store Ref", amount: "30", on: day(ctx, 3))
    buy(ctx.checking, "Autopay", amount: "-30", on: day(ctx, 4))
    connect(ctx)
    assert other(ctx.conn, "Autopay") == "Zorblax Store Ref"
    refute ctx.conn |> open(page(ctx.conn, "Zorblax Store Ref")) |> has_element?("#refunded")

    # Once it is said to be none, it can pay a purchase back.
    click(ctx.conn, "Autopay", "It isn't a Transfer")
    view = open(ctx.conn, page(ctx.conn, "Zorblax Store Ref"))
    view |> form("#refund", refund: %{search: "zorblax"}) |> render_change()
    view |> element("#purchases button") |> render_click()
    view = open(ctx.conn, page(ctx.conn, "Zorblax Store Ref"))
    assert has_element?(view, "#purchase")
    refute has_element?(view, "#transferred .panel")

    click(ctx.conn, "Autopay", "Let Spending choose")
    assert other(ctx.conn, "Autopay") == nil
    view = open(ctx.conn, page(ctx.conn, "Autopay"))
    html = view |> form("#transfer", transfer: %{search: "ref"}) |> render_change()
    assert html =~ "There is no such Transaction"
  end

  test "a link stays when either settles, and with the one that a duplicate becomes", ctx do
    out = buy(ctx.checking, "Autopay", amount: "-20", pending: true)
    came = buy(ctx.card, "Thanks", amount: "19", pending: true)
    connect(ctx)
    link(ctx.conn, "Autopay", "thanks")
    StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.checking.account, out, [])
    StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.card.account, came, [])
    sync_now(ctx)
    assert other(ctx.conn, "Autopay") == "Thanks"
    assert length(rows(ctx.conn)) == 2
  end

  test "deleting one side leaves the other to Spending", %{conn: conn} do
    [wallet, jar] = for name <- ["Wallet", "Jar"], do: add_account(conn, name: name)
    add_transaction(conn, wallet, description: "Out", amount: "5")
    gone = add_transaction(conn, jar, description: "In", amount: "6", direction: "credit")
    link(conn, "Out", "in")
    conn |> open(gone) |> element("button", "Delete") |> render_click()
    assert other(conn, "Out") == nil
    add_transaction(conn, jar, description: "In", amount: "5", direction: "credit")
    assert other(conn, "Out") == "In"
  end

  defp disconnect(ctx) do
    view = open(ctx.conn, "/connections")
    [path] = view |> query("a.delete") |> LazyHTML.attribute("href") |> Enum.take(1)
    ctx.conn |> open(path) |> element("button", "Disconnect") |> render_click()
    TestClock.advance(ctx.app.clock, minute: 1)
  end

  test "what the User said, and their month, outlive connecting again", ctx do
    for {name, amount, days} <- [
          {"With Fee", "-283", 9},
          {"Refused", "-50", 9},
          {"Rent", "-9", 2}
        ],
        do: buy(ctx.checking, name, amount: amount, on: day(ctx, days))

    for {name, amount, days} <- [
          {"Thanks", "280", 8},
          {"Not From There", "50", 8},
          {"Tea", "-3", 2}
        ],
        do: buy(ctx.card, name, amount: amount, on: day(ctx, days))

    connect(ctx)
    link(ctx.conn, "With Fee", "thanks")
    click(ctx.conn, "Refused", "It isn't a Transfer")
    settings = open(ctx.conn, "/settings")
    settings |> form("#settings", settings: %{month_start: "14"}) |> render_submit()
    disconnect(ctx)

    for id <- [ctx.checking.account, ctx.card.account],
        do: StandInSimpleFIN.renew_ids(ctx.simplefin, id)

    connect(ctx)

    for _ <- 1..2 do
      assert length(rows(ctx.conn)) == 6
      assert other(ctx.conn, "With Fee") == "Thanks"
      assert other(ctx.conn, "Refused") == nil
      assert shown(ctx.conn, "/") =~ "Jun 14, 2026 to Jul 13, 2026"
      sync_now(ctx)
    end
  end

  test "two Accounts that become one keep a Transfer with another, but none between them", ctx do
    for {name, amount, days} <- [{"Autopay", "-283", 9}, {"Out", "-50", 4}, {"In", "45", 3}],
        do: buy(ctx.checking, name, amount: amount, on: day(ctx, days))

    StandInSimpleFIN.add_transaction(ctx.simplefin, ctx.card.account, description: "Tea")
    connect(ctx)
    disconnect(ctx)
    StandInSimpleFIN.renew_ids(ctx.simplefin, ctx.checking.account, name: "Everyday")
    connect(ctx)
    view = open(ctx.conn, "/")
    {:error, {_, %{to: new}}} = view |> element("#accounts a", "Everyday") |> render_click()
    # What each Account has of its own to link
    jar = add_account(ctx.conn, name: "Jar")
    add_transaction(ctx.conn, jar, description: "Thanks", amount: "280", direction: "credit")
    row = fn path, name -> Enum.find(rows(ctx.conn, path), &(&1.name == name)).path end

    choose = fn path, search, other ->
      view = open(ctx.conn, path)
      view |> form("#transfer", transfer: %{search: search}) |> render_change()

      view
      |> element("#other-sides [phx-value-other='#{Path.basename(other)}']")
      |> render_click()
    end

    choose.(row.(new, "Autopay"), "thanks", row.(jar, "Thanks"))
    view = open(ctx.conn, "/")
    {:error, {_, %{to: earlier}}} = view |> element("#accounts a", "Checking") |> render_click()
    choose.(row.(earlier, "Out"), "in", row.(new, "In"))

    ctx.conn |> open(new) |> element("button", "It's the same") |> render_click()
    assert other(ctx.conn, "Autopay") == "Thanks"
    assert other(ctx.conn, "Out") == nil
    # So that it can be another's.
    add_transaction(ctx.conn, jar,
      description: "Saved",
      amount: "50",
      direction: "credit",
      date: day(ctx, 3)
    )

    assert other(ctx.conn, "Out") == "Saved"
  end

  test "deleting an Account that made one unsure links it", %{conn: conn} do
    [wallet, jar, box] = for name <- ["Wallet", "Jar", "Box"], do: add_account(conn, name: name)
    add_transaction(conn, wallet, description: "Out", amount: "5")

    for {account, name} <- [{jar, "Jarred"}, {box, "Boxed"}],
        do: add_transaction(conn, account, description: name, amount: "5", direction: "credit")

    assert other(conn, "Out") == nil
    conn |> open(box <> "/delete") |> element("button", "Delete") |> render_click()
    assert other(conn, "Out") == "Jarred"
  end

  test "a User who has one Account isn't asked, and nobody can link another's", ctx do
    conn = ctx.conn
    wallet = add_account(conn, name: "Wallet")
    out = add_transaction(conn, wallet, description: "Out", amount: "5")
    refute conn |> open(out) |> has_element?("#transferred .panel")
    add_account(conn, name: "Jar")
    ben = sign_in(ctx.app, "ben")
    fields = [description: "Bens", amount: "5", direction: "credit"]
    bens = add_transaction(ben, add_account(ben), fields)
    view = open(conn, out)
    html = view |> form("#transfer", transfer: %{search: "bens"}) |> render_change()
    assert html =~ "There is no such Transaction"
    same_way = add_transaction(conn, wallet, description: "Same way", amount: "5")

    click =
      &render_click(with_target(&1, "#transferred"), "link", %{"other" => Path.basename(&2)})

    click.(view, same_way)
    assert other(conn, "Out") == nil
    Process.flag(:trap_exit, true)
    catch_exit(click.(open(conn, out), bens))
    assert other(conn, "Out") == nil
    refute ben |> open(bens) |> has_element?("#other-side")
  end

  test "a Category that the User chose for a Transfer still shows", ctx do
    buy(ctx.checking, "Autopay", amount: "-280", on: day(ctx, 9))
    buy(ctx.card, "Thanks", amount: "280", on: day(ctx, 8))
    connect(ctx)
    view = open(ctx.conn, page(ctx.conn, "Autopay"))
    view |> form("#edit", edit: %{category_id: option(view, "Gifts")}) |> render_submit()
    assert Enum.map(rows(ctx.conn), & &1.categories) == [["Moved"], ["Moved", "Gifts"]]
  end
end
