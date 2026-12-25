defmodule Spending.OverviewTest do
  @moduledoc "The page the App opens on: its pictures, what is behind them, and its sections in the User's own order."
  use SpendingWeb.OverviewCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 3]

  @all ~w(month where coming budgets net latest balances)

  defp add(ctx, amount, date, fields),
    do: add_transaction(ctx.conn, ctx.account, [amount: amount, date: date] ++ fields)

  defp add_bank(ctx, name) do
    bank = StandInSimpleFIN.add_bank(ctx.app.simplefin, "Village Bank")
    StandInSimpleFIN.add_account(ctx.app.simplefin, bank, name: name, balance: "9")
  end

  defp connect(ctx),
    do: connect_simplefin(ctx.conn, StandInSimpleFIN.setup_token(ctx.app.simplefin))

  test "a new User sees how to connect SimpleFIN, and no empty sections", ctx do
    new = open(sign_in(ctx.app, "ben"), "/")
    assert text(query(new, "#welcome")) =~ "Hello, ben"
    assert has_element?(new, "#welcome a[href='/connections']", "Connect SimpleFIN")
    assert has_element?(new, "#welcome a[href='/accounts/new']")
    assert sections(new) == []
    assert sections(once(ctx.conn, "/")) == @all
  end

  test "each day has its everyday spending, without bills, Transfers or what came in", ctx do
    repeat(ctx, "Rent", ["900"], ~w(2026-04-03 2026-05-03 2026-06-03))
    repeat(ctx, "Phone", ["30"], ~w(2026-03-20 2026-04-20 2026-05-20))
    add(ctx, "1230", "2026-06-02", direction: "credit", description: "Piano sold")
    add(ctx, "12", "2026-06-03", description: "Lunch")
    add(ctx, "3", "2026-06-03", description: "Coffee")
    add(ctx, "45", "2026-06-15", description: "Shoes")
    card = add_account(ctx.conn, name: "Card")
    add(ctx, "70", "2026-06-08", description: "Card payment")

    add_transaction(ctx.conn, card,
      amount: "70",
      date: "2026-06-08",
      direction: "credit",
      description: "Thank you"
    )

    # 1230 less 960 and 30 to come: 240 for 15 days
    view = open(ctx.conn, "/")
    assert ["Left to spend", "$240", "$16 a day for 15 days", _] = middle(view)
    assert %{spent: "$15.00", bills: "Rent $900.00", kind: "ok"} = day(view, "2026-06-03")
    assert %{spent: "$0.00", bills: "", kind: "ok"} = day(view, "2026-06-08")
    assert %{spent: "$45.00over", kind: "over"} = day(view, "2026-06-15")
    assert %{spent: "still to come", bills: "Phone $30.00"} = day(view, "2026-06-20")
    assert Enum.count(query(view, "[data-day]")) == 30

    for selector <- ["[data-day='2026-06-03'] td:first-of-type a", ".day[href*='2026-06-03']"],
        do: assert(behind(ctx.conn, view, selector) == {"$15.00", ["Coffee", "Lunch"]})

    titles = for t <- query(view, ".month-circle title"), do: text(t)
    assert "Jun 15: $45.00 spent" in titles
    assert "Phone" in titles
  end

  test "a day too large to fit is cut off and shows its amount", ctx do
    add(ctx, "3000", "2026-06-01", direction: "credit", description: "Piano sold")
    add(ctx, "1500", "2026-06-04", description: "Bike")
    view = open(ctx.conn, "/")
    assert for(t <- query(view, "text.cut"), do: text(t)) == ["$1,500"]
  end

  test "Categories are bubbles whose area is the amount", ctx do
    add(ctx, "400", "2026-06-02", category: "Groceries", description: "Market")
    add(ctx, "100", "2026-06-03", category: "Eating out › Coffee", description: "Beans")
    add(ctx, "25", "2026-06-04", category: "Groceries", direction: "credit", description: "Back")
    add(ctx, "80", "2026-06-05", description: "Qwxy")
    add(ctx, "80", "2026-05-31", category: "Gifts")
    view = open(ctx.conn, "/")
    assert bubbles(view) == ["Groceries $375", "Eating out $100", "Other $80"]

    [groceries, eating, none] =
      for r <- view |> query("#bubbles .bubble") |> LazyHTML.attribute("r"),
          do: String.to_float(r) ** 2

    assert_in_delta groceries / eating, 3.75, 0.05
    assert_in_delta eating / none, 1.25, 0.03

    # What came back is taken off.
    assert behind_bubble(ctx.conn, view, "Groceries") ==
             {"−$375.00", ["Back", "Market"]}

    assert behind_bubble(ctx.conn, view, "Eating") == {"−$100.00", ["Beans"]}
    assert behind_bubble(ctx.conn, view, "Other") == {"−$80.00", ["Qwxy"]}
    assert text(query(view, "#where .behind")) == "$580.00 spent"
  end

  test "the smallest Categories are one bubble, which opens all of them", ctx do
    add(ctx, "900", "2026-06-02", category: "Housing", description: "Roof")

    for {name, n} <- Enum.with_index(["Groceries", "Gifts", "Travel", "Health"], 1),
        do: add(ctx, "#{n}", "2026-06-0#{n}", category: name, description: name)

    view = open(ctx.conn, "/")
    assert bubbles(view) == ["Housing $900", "Other $10"]

    assert behind_bubble(ctx.conn, view, "Other") ==
             {"−$10.00", ["Gifts", "Groceries", "Health", "Travel"]}
  end

  test "many Categories of one size aren't all in one bubble", ctx do
    for n <- 1..20 do
      add_category(ctx.conn, name: "Kind #{n}", color: "1")
      add(ctx, "50", "2026-06-10", description: "Shop #{n}", category: "Kind #{n}")
    end

    shown = bubbles(once(ctx.conn, "/"))
    assert length(shown) > 4
    assert Enum.count(shown, &(&1 =~ "Other")) == 1
  end

  test "bubbles stay apart and inside the drawing", ctx do
    for {amount, n} <- Enum.with_index(~w(900 700 650 400 300 250 210 200 180 150), 1) do
      add_category(ctx.conn, name: "Kind #{n}")
      add(ctx, amount, "2026-06-02", category: "Kind #{n}")
    end

    circles =
      for c <- query(open(ctx.conn, "/"), "#bubbles .bubble") do
        [x, y, r] =
          for a <- ~w(cx cy r), do: c |> LazyHTML.attribute(a) |> hd() |> String.to_float()

        {x, y, r}
      end

    assert length(circles) > 4

    for {{x, y, r}, n} <- Enum.with_index(circles, 1) do
      assert x - r >= 0 and x + r <= 690 and y - r >= 0 and y + r <= 350

      for {ox, oy, other} <- Enum.drop(circles, n),
          do: assert(:math.sqrt((x - ox) ** 2 + (y - oy) ** 2) > r + other)
    end
  end

  test "budgets, coming bills, balances and the latest are there and lead on", ctx do
    repeat(ctx, "Phone", ["30"], ~w(2026-03-20 2026-04-20 2026-05-20))
    add(ctx, "60", "2026-06-12", category: "Groceries", description: "Market")
    add_budget(ctx.conn, [ctx.account], %{"Groceries" => "50", "Gifts" => "20"})
    view = open(ctx.conn, "/")

    # The fullest first
    assert for(l <- query(view, "#budgets .limits .left"), do: text(l)) ==
             ["$10.00 over", "$20.00 left"]

    assert behind(ctx.conn, view, "#budgets .limits a") == {"−$60.00", ["Market"]}
    assert text(query(view, "#coming-up li:first-child")) =~ "Phone, Jun 20"
    assert text(query(view, "#coming header")) =~ "Bills up to Jun 30 are already counted"

    assert text(query(view, "#latest li:first-child")) =~ "Market"
    assert text(query(view, "#latest li:first-child")) =~ "Jun 12, Groceries"
    assert Enum.count(query(view, "#latest li")) == 4
    assert text(query(view, "a.net-worth[href='/net-worth']")) == "Net Worth−$150.00"
  end

  test "what is To Review is counted, and leads to the review", ctx do
    refute has_element?(open(ctx.conn, "/"), "#to-review")
    account = add_bank(ctx, "Oddly named")

    # Two alike on one day may be one.
    for {id, day} <- [{"a", 13}, {"b", 14}],
        do:
          StandInSimpleFIN.add_transaction(ctx.app.simplefin, account,
            id: id,
            description: "SHELL OIL 57444",
            amount: "-5",
            on: Date.new!(2026, 6, day)
          )

    connect(ctx)
    review = open(ctx.conn, "/review")
    transactions = Enum.count(query(review, "#transactions li"))
    accounts = Enum.count(query(review, "#accounts a"))
    assert transactions + accounts > 0
    strip = text(query(open(ctx.conn, "/"), "a#to-review[href='/review']"))
    if transactions > 0, do: assert(strip =~ "#{transactions} Transaction")
    if accounts > 0, do: assert(strip =~ "#{accounts} Account")
  end

  test "sections can be moved, by drag or by button, and hidden, and stay so", ctx do
    view = open(ctx.conn, "/")
    refute has_element?(view, "#sections")
    view |> element("#arrange") |> render_click()
    assert has_element?(view, "#up-month[disabled]")
    assert has_element?(view, "#down-accounts[disabled]")

    view |> element("#up-accounts") |> render_click()
    assert text(query(view, "#arrange-panel [role=status]")) == "Accounts is number 7 of 8."
    assert sections(view) == ~w(month where coming budgets net balances latest)

    # As the drag does
    view |> element("#sections") |> render_hook("place", %{section: "accounts", to: 0})
    assert sections(view) == ~w(balances month where coming budgets net latest)
    view |> element("#show-coming_up") |> render_click()
    assert text(query(view, "#arrange-panel [role=status]")) == "Coming up is hidden."
    chosen = ~w(balances month where budgets net latest)
    assert sections(view) == chosen

    assert sections(once(sign_in(ctx.app, "ana"), "/")) == chosen
    ben = sign_in(ctx.app, "ben")
    add_account(ben)
    assert sections(once(ben, "/")) == @all

    view |> element("#show-coming_up", "Show") |> render_click()
    assert "coming" in sections(view)
    view |> element("button", "Put everything back") |> render_click()
    assert sections(once(ctx.conn, "/")) == @all
  end

  test "every section can be hidden, and what makes no sense changes nothing", ctx do
    view = open(ctx.conn, "/")
    view |> element("#arrange") |> render_click()
    for section <- ["x", nil, 1], do: render_hook(view, "place", %{section: section, to: 1})
    assert sections(view) == @all
    render_hook(view, "place", %{section: "month", to: 99})
    assert List.last(sections(view)) == "month"
    render_hook(view, "place", %{section: "month", to: -5})
    assert sections(view) == @all

    for name <- ~w(month categories coming_up alerts budgets net latest accounts),
        do: view |> element("#show-#{name}") |> render_click()

    assert sections(view) == []
    assert render(view) =~ "You hid every section."
  end

  test "an open page has what a sync brought", ctx do
    view = open(ctx.conn, "/")
    add_bank(ctx, "From the bank")
    connect(ctx)
    until(fn -> has_element?(view, "#accounts a", "From the bank") end)
  end
end
