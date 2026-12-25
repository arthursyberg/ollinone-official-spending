defmodule Spending.SearchTest do
  @moduledoc "Finding Transactions by what is known of them."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    conn = sign_in(app, "ana")
    checking = add_account(conn, name: "Checking")
    card = add_account(conn, name: "Card")

    bakery =
      add(conn, checking, "Corner Bakery", "12.50", 1, category: "Groceries")

    violin = add(conn, card, "Violin", "1234.50", 2, category: "Fun › Hobbies")
    coffee = add(conn, card, "Blue Cup", "4", 3, category: "Eating out › Coffee")

    pay =
      add(conn, checking, "Acme", "2000", 4, category: "Income › Paycheck", direction: "credit")

    edit(conn, bakery, note: "For Mia's birthday", tags_text: "party, family")
    edit(conn, violin, tags_text: "music")

    %{app: app, conn: conn, checking: checking, card: card, coffee: coffee, pay: pay}
  end

  defp add(conn, account, name, amount, day, fields),
    do:
      add_transaction(
        conn,
        account,
        [description: name, amount: amount, date: "2026-06-0#{day}"] ++ fields
      )

  defp edit(conn, path, fields) do
    view = once(conn, path)
    view |> form("#transaction", transaction: %{edit: Map.new(fields)}) |> render_submit()
  end

  defp open(conn, path \\ "/transactions") do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp search(view, filter) do
    more = element(view, "button", "More filters")
    if has_element?(more), do: render_click(more)
    view |> form("#search", filter: filter) |> render_change()
    view
  end

  defp texts(view, selector) do
    for e <- view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector),
        do: e |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end

  defp names(view), do: texts(view, "#transactions a b:first-child")
  defp found(conn, filter), do: conn |> once("/transactions") |> search(filter) |> names()

  defp settings(view) do
    html = view |> render() |> LazyHTML.from_document()

    inputs =
      for i <- LazyHTML.query(html, "#search input:not([type=checkbox], [type=hidden])"),
          do: LazyHTML.attribute(i, "value")

    checked = html |> LazyHTML.query("#search input[checked]") |> Enum.count()
    {inputs, checked, texts(view, "#search option[selected]")}
  end

  test "one text finds a name, a note, an amount, a Category or a tag", ctx do
    for {text, names} <- [
          {"corner b", ["Corner Bakery"]},
          {"BIRTHDAY", ["Corner Bakery"]},
          {"12.5", ["Corner Bakery"]},
          {"1,234.50", ["Violin"]},
          {"grocer", ["Corner Bakery"]},
          {"eating", ["Blue Cup"]},
          {"music", ["Violin"]},
          {" acme ", ["Acme"]},
          {"100%", []},
          {"", ["Acme", "Blue Cup", "Violin", "Corner Bakery"]}
        ],
        do: assert(found(ctx.conn, %{text: text}) == names, "for #{text}")
  end

  test "filters narrow it down, alone and together", ctx do
    view = open(ctx.conn)
    search(view, %{})
    groceries = option(view, "Groceries")
    eating_out = option(view, "Eating out")

    for {filter, names} <- [
          {%{from: "2026-06-03"}, ["Acme", "Blue Cup"]},
          {%{to: "2026-06-01"}, ["Corner Bakery"]},
          {%{from: "2026-06-02", to: "2026-06-03"}, ["Blue Cup", "Violin"]},
          {%{account: Path.basename(ctx.card)}, ["Blue Cup", "Violin"]},
          {%{category: groceries}, ["Corner Bakery"]},
          {%{category: eating_out}, ["Blue Cup"]},
          {%{tag: "family"}, ["Corner Bakery"]},
          {%{least: "12.50"}, ["Acme", "Violin", "Corner Bakery"]},
          {%{most: "12.5"}, ["Blue Cup", "Corner Bakery"]},
          {%{way: "in"}, ["Acme"]},
          {%{account: Path.basename(ctx.card), most: "10", text: "coffee"}, ["Blue Cup"]},
          {%{tag: "music", way: "in"}, []}
        ],
        do: assert(found(ctx.conn, filter) == names, "for #{inspect(filter)}")
  end

  test "To Review is only what Spending isn't sure of", ctx do
    add(ctx.conn, ctx.checking, "Zzyzx Unheard Of", "3", 5, [])
    add(ctx.conn, ctx.checking, "Starbucks", "3", 6, [])
    review = open(ctx.conn, "/review") |> names()
    assert found(ctx.conn, %{review: "yes"}) == review
  end

  test "a Split is found by each of its Categories, and only that part adds up", ctx do
    view = open(ctx.conn, ctx.pay)
    travel = option(view, "Travel")

    view
    |> render_submit("save", %{
      "transaction" => %{
        "edit" => %{
          "splits_sort" => ["0"],
          "splits" => %{"0" => %{"category_id" => travel, "amount_text" => "150"}}
        }
      }
    })

    view = ctx.conn |> open() |> search(%{category: travel})
    assert names(view) == ["Acme"]
    assert texts(view, "#sum .amount") == ["+$150.00"]
    view = search(view, %{category: option(view, "Income › Paycheck")})
    assert texts(view, "#sum .amount") == ["+$1,850.00"]
  end

  test "what makes no sense is said, and what was found stays", ctx do
    view = ctx.conn |> open() |> search(%{text: "violin"})
    assert view |> search(%{least: "lots"}) |> render() =~ "Write an amount like"
    assert names(view) == ["Violin"]
    refute "" in texts(view, "#search option")

    assert view |> search(%{least: "9", most: "8"}) |> render() =~
             "Write at least as much as the lowest amount"

    assert view
           |> search(%{least: "", most: "", from: "2026-06-02", to: "2026-06-01"})
           |> render() =~
             "This is before the first day"
  end

  test "what was selected is let go of when something else is looked for", ctx do
    view = open(ctx.conn)
    view |> element("button", "Select all shown") |> render_click()
    assert render(view) =~ "Change 4 Transactions"
    refute view |> search(%{text: "violin"}) |> render() =~ ~r/Change \d+ Transaction/
  end

  test "a saved filter reopens with the same settings", ctx do
    view = open(ctx.conn)
    search(view, %{})

    search(view, %{
      text: "b",
      from: "2026-06-01",
      to: "2026-06-30",
      account: Path.basename(ctx.card),
      category: option(view, "Eating out"),
      way: "out",
      least: "3.50",
      most: "10"
    })

    was = settings(view)
    assert names(view) == ["Blue Cup"]
    view |> form("#save-filter", saved: %{name: "Little treats"}) |> render_submit()
    assert texts(view, "#filters a") == ["Little treats"]

    # Another day, from the page with everything
    TestClock.advance(ctx.app.clock, day: 40)
    view = open(sign_in(ctx.app, "ana"))
    assert length(names(view)) == 4
    view |> element("#filters a", "Little treats") |> render_click()
    assert names(view) == ["Blue Cup"]
    assert settings(view) == was

    # One with the same name takes its place.
    search(view, %{text: "zz"})
    view |> form("#save-filter", saved: %{name: "Little treats"}) |> render_submit()
    assert texts(view, "#filters a") == ["Little treats"]
    assert ctx.conn |> open() |> element("#filters a") |> render_click() =~ "There are none."

    # It is only theirs.
    ben = sign_in(ctx.app, "ben")
    add_account(ben)
    assert texts(open(ben), "#filters a") == []

    view = open(ctx.conn)
    view |> element("#filters a") |> render_click()
    view |> element("button", "Delete this filter") |> render_click()
    assert texts(view, "#filters a") == []
    assert names(view) == []
  end

  test "a filter needs a name", ctx do
    view = ctx.conn |> open() |> search(%{text: "violin"})
    assert view |> form("#save-filter", saved: %{name: " "}) |> render_submit() =~ "Fill this in"
  end

  test "a saved filter follows its Category, and goes with its Account", ctx do
    category = add_category(ctx.conn, name: "Snacks")
    view = open(ctx.conn)
    search(view, %{})
    search(view, %{category: option(view, "Snacks")})
    view |> form("#save-filter", saved: %{name: "Snacks"}) |> render_submit()
    search(view, %{category: "", account: Path.basename(ctx.card)})
    view |> form("#save-filter", saved: %{name: "Card"}) |> render_submit()

    delete = open(ctx.conn, category <> "/delete")
    to = option(delete, "Fun › Hobbies")
    delete |> form("#delete", delete: %{to: to}) |> render_submit()
    view = open(ctx.conn)
    view |> element("#filters a", "Snacks") |> render_click()
    assert names(view) == ["Violin"]

    open(ctx.conn, ctx.card <> "/delete") |> element("button", "Delete") |> render_click()
    assert ctx.conn |> open() |> texts("#filters a") == ["Snacks"]
  end

  test "Accounts others share are searched, by what is shown of them", ctx do
    ben = sign_in(ctx.app, "ben")
    add(ben, add_account(ben, name: "Bens"), "Bens Bakery", "3", 1, [])
    assert found(ben, %{text: "bakery"}) == ["Bens Bakery"]
    share(ctx.conn, ctx.checking, "ben")

    # Also while he doesn't count it in his totals, and before he asks for more filters
    view = open(ben)
    view |> form("#search", filter: %{text: "bakery"}) |> render_change()
    assert Enum.sort(names(view)) == ["Bens Bakery", "Corner Bakery"]
    assert Enum.sort(found(ben, %{text: "bakery"})) == ["Bens Bakery", "Corner Bakery"]
    view = ben |> open() |> search(%{account: Path.basename(ctx.checking), text: "bakery"})
    assert names(view) == ["Corner Bakery"]
    view |> form("#save-filter", saved: %{name: "Anas"}) |> render_submit()
    assert found(ben, %{text: "violin"}) == []

    stop_sharing(ctx.conn, ctx.checking)
    assert found(ben, %{text: "bakery"}) == ["Bens Bakery"]
    assert texts(open(ben), "#filters a") == []
  end
end
