defmodule Spending.CategorizingTest do
  @moduledoc "Categories that Spending gives by itself, what it learns, and To Review."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    checking = StandInSimpleFIN.add_account(app.simplefin, bank, balance: "1000")
    %{app: app, simplefin: app.simplefin, checking: checking, ana: sign_in(app, "ana")}
  end

  # Connects with these in the bank, the newest first.
  defp bring_in(ctx, transactions) do
    today = ctx.app.clock |> TestClock.now() |> DateTime.to_date()

    for {fields, n} <- Enum.with_index(transactions) do
      fields = if is_binary(fields), do: [description: fields], else: fields
      fields = Keyword.merge([amount: "-#{n + 1}", on: Date.add(today, -n - 1)], fields)
      StandInSimpleFIN.add_transaction(ctx.simplefin, ctx.checking, fields)
    end

    connect_simplefin(ctx.ana, StandInSimpleFIN.setup_token(ctx.simplefin))
  end

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  # Each row's name and Category, with "?" after one To Review.
  defp rows(conn, path \\ "/transactions"), do: conn |> once(path) |> rows_of()

  defp rows_of(view) do
    for row <- query(view, "#transactions li") do
      text = &(row |> LazyHTML.query(&1) |> LazyHTML.text() |> String.trim())

      {text.("a b:first-child"),
       text.(".category") <> if(text.(".to-review") != "", do: "?", else: "")}
    end
  end

  # As a User does at a cash Account, a minute after the last thing they did.
  defp add(ctx, conn, account, description, fields \\ []) do
    TestClock.advance(ctx.app.clock, minute: 1)
    add_transaction(conn, account, [description: description] ++ fields)
  end

  defp choose(ctx, path, category) do
    TestClock.advance(ctx.app.clock, minute: 1)
    view = open(ctx.ana, path)
    [form] = view |> query("#edit, #transaction") |> LazyHTML.attribute("id")
    id = option(view, category)
    fields = if form == "edit", do: %{category_id: id}, else: %{edit: %{category_id: id}}
    view |> form("#" <> form, %{form => fields}) |> render_submit()
  end

  defp page_of(conn, name) do
    conn
    |> once("/transactions")
    |> query("#transactions a")
    |> Enum.find(&(LazyHTML.text(&1) =~ name))
    |> LazyHTML.attribute("href")
    |> hd()
  end

  defp select(view, name) do
    ids =
      for row <- query(view, "#transactions li"),
          LazyHTML.text(row) =~ name,
          id <- row |> LazyHTML.query("input") |> LazyHTML.attribute("value"),
          do: id

    view |> form("#bulk") |> render_change(%{"ids" => ids})
  end

  test "every Transaction gets a Category, and what isn't sure is To Review", ctx do
    known = [
      {"SQ *BLUE BOTTLE COFFEE", "Coffee"},
      {"POS DEBIT WHOLEFDS MKT 10234 SEATTLE WA", "Groceries"},
      {"MCDONALD'S #4417 CHICAGO IL", "Restaurants"},
      {"NETFLIX.COM 866-579-7172 CA", "Streaming"},
      {"COSTCO GAS #0123", "Fuel"},
      {"COSTCO WHSE #0123", "Groceries"},
      {"UBER EATS", "Takeaway"},
      {"UBER TRIP", "Public transport"},
      {"INTEREST CHARGE ON PURCHASES", "Bank fees"},
      {[description: "ACME CORP PAYROLL", amount: "2000"], "Paycheck"},
      {[description: "INTEREST PAID", amount: "2"], "Interest"},
      # A refund counts for the Category of the purchase.
      {[description: "Netflix", amount: "9"], "Streaming"},
      # Likely, and nothing to go by
      {"Corner Market", "Groceries?"},
      {"Joe's Pizza", "Restaurants?"},
      {"SHELL BEACH", "Fuel?"},
      {"Zorblax", "Other?"},
      {"000123456", "Other?"}
    ]

    bring_in(ctx, Enum.map(known, &elem(&1, 0)))
    assert ctx.ana |> rows() |> Enum.map(&elem(&1, 1)) == Enum.map(known, &elem(&1, 1))

    # Nothing is asked of anyone but the bank.
    assert ctx.simplefin |> StandInSimpleFIN.requests() |> Enum.map(& &1.kind) |> Enum.uniq() ==
             [:claim, :accounts]

    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  test "a correction comes before the built-in list, for later ones from that merchant", ctx do
    bring_in(ctx, ["SQ *BLUE BOTTLE 0042", "BLUE BOTTLE 0077", "Zorblax"])
    choose(ctx, page_of(ctx.ana, "Blue Bottle"), "Gifts")
    choose(ctx, page_of(ctx.ana, "Zorblax"), "Fun › Hobbies")
    # What was there is as it was.
    before = [{"Blue Bottle", "Gifts"}, {"Blue Bottle", "Coffee"}, {"Zorblax", "Hobbies"}]
    assert rows(ctx.ana) == before

    account = add_account(ctx.ana)
    add(ctx, ctx.ana, account, "blue bottle")
    add(ctx, ctx.ana, account, "ZORBLAX")
    add(ctx, ctx.ana, account, "Blue Bottle Cafe")

    assert rows(ctx.ana, account) == [
             {"Blue Bottle Cafe", "Coffee"},
             {"ZORBLAX", "Hobbies"},
             {"blue bottle", "Gifts"}
           ]
  end

  test "a sync uses what was learned too, and leaves what is there as it is", ctx do
    %{simplefin: simplefin, ana: ana} = ctx
    today = ctx.app.clock |> TestClock.now() |> DateTime.to_date()
    add = &StandInSimpleFIN.add_transaction(simplefin, ctx.checking, [description: &1] ++ &2)
    pending = add.("STARBUCKS 1001", amount: "-4", pending: true)
    add.("STARBUCKS 1002", amount: "-5", on: Date.add(today, -60))
    StandInSimpleFIN.hold(simplefin)
    StandInSimpleFIN.release(simplefin, 1)
    view = open(ana, "/connections")
    token = StandInSimpleFIN.setup_token(simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> rows(ana) == [{"Starbucks", "Coffee"}] end)

    add(ctx, ana, add_account(ana), "Starbucks", category: "Gifts")
    changed = [description: "PETCO 1201"]
    StandInSimpleFIN.change_transaction(simplefin, ctx.checking, pending, changed)
    StandInSimpleFIN.release(simplefin)
    until(fn -> render(view) =~ "All your history is in" end)

    # The Pending one got another name, so another guess.
    assert Enum.sort(rows(ana)) ==
             [{"Petco", "Pets"}, {"Starbucks", "Gifts"}, {"Starbucks", "Gifts"}]
  end

  test "the latest correction counts, and undoing it unlearns it", ctx do
    account = add_account(ctx.ana)
    first = add(ctx, ctx.ana, account, "Starbucks")
    second = add(ctx, ctx.ana, account, "Starbucks")
    choose(ctx, second, "Gifts")
    choose(ctx, first, "Travel")
    add(ctx, ctx.ana, account, "Starbucks")
    assert [{_, "Travel"} | _] = rows(ctx.ana, account)

    choose(ctx, first, "Fun")
    ctx.ana |> once(account) |> element("#undo") |> render_click()
    add(ctx, ctx.ana, account, "Starbucks")
    assert [{_, "Travel"}, {_, "Travel"}, {_, "Gifts"}, {_, "Travel"}] = rows(ctx.ana, account)
    choose(ctx, first, "Let Spending choose: Coffee")

    # Leaving it to Spending again unlearns it as well.
    choose(ctx, second, "Let Spending choose: Coffee")
    add(ctx, ctx.ana, account, "Starbucks")
    assert [{_, "Coffee"} | _] = rows(ctx.ana, account)
  end

  test "a correction settles the older ones from there that aren't sure, and undoing it asks again",
       ctx do
    account = add_account(ctx.ana)
    [first, _, _] = for _ <- 1..3, do: add(ctx, ctx.ana, account, "Zorblax")
    all = &List.duplicate({"Zorblax", &1}, 3)
    assert rows(ctx.ana, "/review") == all.("Other?")

    choose(ctx, first, "Travel")
    assert rows(ctx.ana, "/review") == []
    assert rows(ctx.ana) == all.("Travel")
    ctx.ana |> once("/transactions") |> element("#undo") |> render_click()
    assert rows(ctx.ana, "/review") == all.("Other?")

    # Nor does the mistake stay in the others.
    choose(ctx, first, "Travel")
    choose(ctx, first, "Gifts")
    assert rows(ctx.ana) == all.("Gifts")
    choose(ctx, first, "Let Spending choose: Other")
    assert rows(ctx.ana, "/review") == all.("Other?")

    add(ctx, ctx.ana, account, "Zorblax", category: "Travel")
    assert rows(ctx.ana, "/review") == []
    ctx.ana |> once("/transactions") |> element("#undo") |> render_click()
    assert rows(ctx.ana, "/review") == all.("Other?")
  end

  test "changing many teaches too", ctx do
    account = add_account(ctx.ana)
    add(ctx, ctx.ana, account, "Zorblax")
    view = open(ctx.ana, "/transactions")
    select(view, "Zorblax")
    fields = %{category_id: option(view, "Travel")}
    view |> form("#bulk", bulk: fields) |> render_submit()
    add(ctx, ctx.ana, account, "Zorblax")
    assert rows(ctx.ana) == [{"Zorblax", "Travel"}, {"Zorblax", "Travel"}]
  end

  test "what is learned from one User is nobody else's", ctx do
    ben = sign_in(ctx.app, "ben")
    add(ctx, ctx.ana, add_account(ctx.ana), "Starbucks", category: "Gifts")
    add(ctx, ctx.ana, add_account(ctx.ana), "Zorblax", category: "Gifts")
    account = add_account(ben)
    add(ctx, ben, account, "Starbucks")
    add(ctx, ben, account, "Zorblax")
    assert rows(ben) == [{"Zorblax", "Other?"}, {"Starbucks", "Coffee"}]
    assert rows(ben, "/review") == [{"Zorblax", "Other?"}]
    assert rows(ctx.ana, "/review") == []
  end

  test "a new name by hand gets a new guess, a chosen Category stays", ctx do
    account = add_account(ctx.ana)
    path = add(ctx, ctx.ana, account, "Starbucks")
    rename = &(ctx.ana |> once(path) |> form("#transaction", transaction: %{description: &1}))
    "Netflix" |> rename.() |> render_submit()
    assert rows(ctx.ana) == [{"Netflix", "Streaming"}]
    choose(ctx, path, "Gifts")
    "Petco" |> rename.() |> render_submit()
    assert rows(ctx.ana) == [{"Petco", "Gifts"}]
  end

  test "To Review lists what is unsure, to correct or to keep", ctx do
    bring_in(ctx, ["Zorblax", "Corner Market", "Starbucks", "Quuxly"])
    view = open(ctx.ana, "/review")

    assert rows_of(view) ==
             [{"Zorblax", "Other?"}, {"Corner Market", "Groceries?"}, {"Quuxly", "Other?"}]

    assert ctx.ana |> once(page_of(ctx.ana, "Zorblax")) |> render() =~ "isn&#39;t sure"
    refute ctx.ana |> once(page_of(ctx.ana, "Starbucks")) |> render() =~ "isn&#39;t sure"

    select(view, "Corner Market")
    view |> element("button", "Their Categories are right") |> render_click()
    assert render(view) =~ "1 Category kept."
    assert rows_of(view) == [{"Zorblax", "Other?"}, {"Quuxly", "Other?"}]

    choose(ctx, page_of(ctx.ana, "Zorblax"), "Travel")
    assert rows(ctx.ana, "/review") == [{"Quuxly", "Other?"}]
    view |> element("#undo") |> render_click()
    assert {"Zorblax", "Other?"} in rows_of(view)
    choose(ctx, page_of(ctx.ana, "Zorblax"), "Travel")

    # Both were learned from.
    account = add_account(ctx.ana)
    add(ctx, ctx.ana, account, "Corner Market")
    add(ctx, ctx.ana, account, "Zorblax")
    assert rows(ctx.ana, account) == [{"Zorblax", "Travel"}, {"Corner Market", "Groceries"}]
  end

  test "To Review lists unsure Accounts, and says when there is nothing", ctx do
    assert ctx.ana |> once("/review") |> render() =~ "There is nothing to review."
    bank = StandInSimpleFIN.add_bank(ctx.simplefin, "Other Bank")
    StandInSimpleFIN.add_account(ctx.simplefin, bank, name: "Zorblax 12", balance: "5")
    connect_simplefin(ctx.ana, StandInSimpleFIN.setup_token(ctx.simplefin))
    html = ctx.ana |> once("/review") |> element("#accounts") |> render()
    assert html =~ "Zorblax 12"
    refute html =~ ~r/Checking\s*<svg/
  end

  test "a hidden Category isn't given: the one it is in is, or else Other", ctx do
    account = add_account(ctx.ana)
    view = open(ctx.ana, "/categories")
    hide = &render_click(view, "hide", %{"id" => category_id(ctx.ana, &1)})
    hide.("Eating out › Coffee")
    add(ctx, ctx.ana, account, "Starbucks")
    hide.("Eating out")
    add(ctx, ctx.ana, account, "Starbucks")
    assert rows(ctx.ana) == [{"Starbucks", "Other?"}, {"Starbucks", "Eating out"}]
  end

  test "deleting a Category moves guesses, and what was learned, to the other", ctx do
    account = add_account(ctx.ana)
    category = add_category(ctx.ana, name: "Sailing")
    add(ctx, ctx.ana, account, "Zorblax", category: "Sailing")
    add(ctx, ctx.ana, account, "Zorblax")
    assert rows(ctx.ana) == [{"Zorblax", "Sailing"}, {"Zorblax", "Sailing"}]

    view = open(ctx.ana, category <> "/delete")
    view |> form("#delete", delete: %{to: option(view, "Travel")}) |> render_submit()
    add(ctx, ctx.ana, account, "Zorblax")
    assert ctx.ana |> rows() |> Enum.uniq() == [{"Zorblax", "Travel"}]
  end
end
