defmodule Spending.RulesTest do
  @moduledoc "A User's Rules: what they match, what they set, their order, and past Transactions."
  use SpendingWeb.SyncCase, async: true

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  defp texts(html), do: Enum.map(html, &text/1)

  # Every Transaction by its amount: its name, Categories (with amounts if it is
  # split) and tags.
  defp rows(conn) do
    for row <- conn |> open("/transactions") |> query("#transactions li"), into: %{} do
      parts = row |> LazyHTML.query(".part") |> texts()
      categories = if parts == [], do: row |> LazyHTML.query(".category") |> texts(), else: parts

      {row |> LazyHTML.query("a > .amount") |> text(),
       {row |> LazyHTML.query("a > span > b") |> text(), categories,
        row |> LazyHTML.query(".tag") |> texts()}}
    end
  end

  defp path_of(conn, name) do
    conn
    |> open("/transactions")
    |> query("#transactions a")
    |> Enum.find(&(&1 |> LazyHTML.query("b") |> Enum.at(0) |> text() == name))
    |> LazyHTML.attribute("href")
    |> hd()
  end

  # Fills in a Rule's form as a User does, a row for each split first, and asks
  # what it would change. `:category`, `:account` and `:splits` are by name.
  defp preview(conn, path \\ "/rules/new", fields) do
    view = open(conn, path)
    {splits, fields} = Keyword.pop(fields, :splits, [])

    for n <- 0..(length(splits) - 1)//1 do
      sort = for(i <- 0..(n - 1)//1, do: "#{i}") ++ ["new"]
      view |> form("#rule") |> render_change(%{"rule" => %{"splits_sort" => sort}})
    end

    splits =
      for {{category, percent}, n} <- Enum.with_index(splits),
          into: %{},
          do: {"#{n}", %{category_id: option(view, category), percent: percent}}

    fields =
      Map.new(fields, fn
        {:category, name} -> {:category_id, option(view, name)}
        {:account, name} -> {:account_id, option(view, name)}
        field -> field
      end)

    fields = if splits == %{}, do: fields, else: Map.put(fields, :splits, splits)
    view |> form("#rule", rule: fields) |> render_submit()
    view
  end

  defp add_rule(conn, fields), do: conn |> preview(fields) |> save(:new)

  defp save(view, which) do
    id = %{new: "#save-new", past: "#save-past"}[which]
    {:error, {:live_redirect, %{to: "/rules"}}} = view |> element(id) |> render_click()
    :ok
  end

  defp rule_paths(conn) do
    conn |> open("/rules") |> query("#rules .change") |> LazyHTML.attribute("href")
  end

  test "a new Transaction gets what a Rule says, before what was learned", ctx do
    buy(ctx, "Zorblax", amount: "-10")
    connect(ctx)
    path = path_of(ctx.conn, "Zorblax")
    view = open(ctx.conn, path)

    view
    |> form("#edit", edit: %{category_id: option(view, "Groceries")})
    |> render_submit()

    rule = [merchant: "zorblax", category: "Gifts", tags_text: "odd, fun", new_name: "The Z"]
    add_rule(ctx.conn, rule)

    buy(ctx, "Zorblax", amount: "-20")
    buy(ctx, "Quuxly", amount: "-30")
    sync_now(ctx)

    assert %{
             "−$10.00" => {"Zorblax", ["Groceries"], []},
             "−$20.00" => {"The Z", ["Gifts"], ["odd", "fun"]},
             "−$30.00" => {"Quuxly", ["Other"], []}
           } = rows(ctx.conn)

    # The Rule was sure.
    refute shown(ctx.conn, "/review") =~ "The Z"
  end

  test "it matches on merchant, text, amount, way and Account, all that it says", ctx do
    other = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Savings")

    for {name, amount} <- [
          {"Zorblax", "-10"},
          {"Zorblax Two", "-11"},
          {"SQ *QUUXLY #123 SEATTLE", "-12"},
          {"Vumble", "-50.01"},
          {"Vumble", "-50"},
          {"Vumble", "50.02"},
          {"Zot", "-99.50"}
        ],
        do: buy(ctx, name, amount: amount)

    StandInSimpleFIN.add_transaction(ctx.simplefin, other, description: "Vumble", amount: "-51")
    connect(ctx)

    matched = fn fields ->
      ctx.conn
      |> preview([category: "Gifts"] ++ fields)
      |> query("#preview .changes li > span > small")
      |> texts()
      |> Enum.map(&(&1 |> String.split(", ") |> List.last()))
      |> Enum.sort()
    end

    assert matched.(merchant: " ZORBLAX ") == ["−$10.00"]
    assert matched.(text: "zorblax") == ["−$10.00", "−$11.00"]
    assert matched.(text: "seattle") == ["−$12.00"]
    assert matched.(min_text: "50.01", max_text: "51") == ["$50.02", "−$50.01", "−$51.00"]
    assert matched.(max_text: "10") == ["−$10.00"]
    assert matched.(merchant: "vumble", direction: "credit") == ["$50.02"]
    assert matched.(min_text: "51", account: "Savings") == ["−$51.00"]
    assert matched.(account: "Savings", max_text: "50") == []
  end

  test "a preview changes nothing, and past Transactions only change when asked", ctx do
    buy(ctx, "Zorblax", amount: "-10")
    buy(ctx, "Zorblax", amount: "-20")
    buy(ctx, "Quuxly", amount: "-30")
    connect(ctx)
    before = rows(ctx.conn)
    rule = [merchant: "Zorblax", category: "Gifts", new_name: "The Z", tags_text: "odd"]

    view = preview(ctx.conn, rule)
    shown = view |> query("#preview") |> text()
    assert shown =~ "It matches 2 past Transactions. 2 would change"

    assert view |> query("#preview li:first-child .state > *") |> texts() ==
             ["Now", "Zorblax", "Other", "Then", "The Z", "Gifts", "odd"]

    assert rows(ctx.conn) == before
    assert shown(ctx.conn, "/rules") =~ "no Rules yet"

    # Another word in the form, and what was shown no longer holds.
    view |> form("#rule", rule: %{text: "z"}) |> render_change()
    refute has_element?(view, "#preview")

    add_rule(ctx.conn, rule)
    assert rows(ctx.conn) == before
    sync_now(ctx)
    assert rows(ctx.conn) == before

    # Later, from the Rule's own page
    [path] = rule_paths(ctx.conn)
    ctx.conn |> preview(path, []) |> save(:past)

    assert rows(ctx.conn) == %{
             "−$10.00" => {"The Z", ["Gifts"], ["odd"]},
             "−$20.00" => {"The Z", ["Gifts"], ["odd"]},
             "−$30.00" => {"Quuxly", ["Other"], []}
           }

    view = preview(ctx.conn, path, [])
    assert view |> query("#preview") |> text() =~ "None would change"
    refute has_element?(view, "#save-past")
  end

  test "the first Rule in the User's order wins, for each thing it sets", ctx do
    add_rule(ctx.conn, text: "zorblax", category: "Gifts", tags_text: "first")
    add_rule(ctx.conn, merchant: "Zorblax", category: "Fun", new_name: "The Z")
    buy(ctx, "Zorblax", amount: "-10")
    connect(ctx)
    assert rows(ctx.conn) == %{"−$10.00" => {"The Z", ["Gifts"], ["first"]}}

    [_, second] = rule_paths(ctx.conn)
    view = preview(ctx.conn, second, [])
    assert view |> query("#preview") |> text() =~ "None would change"

    view = open(ctx.conn, "/rules")
    view |> element("[aria-label='Move Rule 2 up']") |> render_click()
    assert view |> query("#rules li:first-child") |> text() =~ "Fun"
    assert [^second, _] = rule_paths(ctx.conn)
    # The order is for what comes from now on.
    assert rows(ctx.conn) == %{"−$10.00" => {"The Z", ["Gifts"], ["first"]}}

    buy(ctx, "Zorblax", amount: "-20")
    sync_now(ctx)
    assert rows(ctx.conn)["−$20.00"] == {"The Z", ["Fun"], ["first"]}

    ctx.conn |> preview(second, []) |> save(:past)
    assert rows(ctx.conn)["−$10.00"] == {"The Z", ["Fun"], ["first"]}
  end

  test "a change made by hand always stays", ctx do
    for amount <- ["-10", "-20", "-30", "-40"], do: buy(ctx, "Zorblax", amount: amount)
    connect(ctx)

    edit = fn amount, fields ->
      [path] =
        for a <- ctx.conn |> open("/transactions") |> query("#transactions a"),
            a |> LazyHTML.query(".amount") |> text() == amount,
            do: a |> LazyHTML.attribute("href") |> hd()

      view = open(ctx.conn, path)
      fields = if name = fields[:category], do: %{category_id: option(view, name)}, else: fields
      view |> form("#edit", edit: fields) |> render_submit()
    end

    edit.("−$10.00", %{category: "Groceries"})
    edit.("−$20.00", %{name: "Mine"})
    edit.("−$30.00", %{tags_text: "own"})

    rule = [
      merchant: "Zorblax",
      category: "Gifts",
      new_name: "The Z",
      tags_text: "odd",
      splits: [{"Fun", "50"}]
    ]

    ctx.conn |> preview(rule) |> save(:past)
    half = fn half -> ["Gifts $#{half}", "Fun $#{half}"] end

    now = %{
      "−$10.00" => {"The Z", ["Groceries"], ["odd"]},
      "−$20.00" => {"Mine", half.("10.00"), ["odd"]},
      "−$30.00" => {"The Z", half.("15.00"), ["own"]},
      "−$40.00" => {"The Z", half.("20.00"), ["odd"]}
    }

    assert rows(ctx.conn) == now

    # Taking away what a Rule gave is by hand too, and can be undone.
    edit.("−$40.00", %{tags_text: "", name: "Zorblax"})
    assert {"Zorblax", _, []} = rows(ctx.conn)["−$40.00"]
    [path] = rule_paths(ctx.conn)
    assert ctx.conn |> preview(path, []) |> query("#preview") |> text() =~ "None would change"
    ctx.conn |> open("/transactions") |> element("#undo") |> render_click()
    assert rows(ctx.conn) == now
  end

  test "splits are in percent, follow the settled amount, and become the User's", ctx do
    add_rule(ctx.conn, merchant: "Zorblax", splits: [{"Fun", "33"}, {"Gifts", "67"}])
    pending = buy(ctx, "Zorblax", amount: "-10.01", pending: true)
    connect(ctx)
    assert %{"−$10.01" => {_, ["Fun $3.30", "Gifts $6.71"], []}} = rows(ctx.conn)

    StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, pending, amount: "-12")
    sync_now(ctx)
    assert %{"−$12.00" => {_, ["Fun $3.96", "Gifts $8.04"], []}} = rows(ctx.conn)

    path = path_of(ctx.conn, "Zorblax")
    view = open(ctx.conn, path)
    view |> form("#edit", edit: %{note: "Just a note"}) |> render_submit()

    view = open(ctx.conn, path)
    first = %{"0" => %{amount_text: "1"}}
    view |> form("#edit", edit: %{splits: first}) |> render_submit()

    assert %{"−$12.00" => {_, ["Other $2.96", "Fun $1.00", "Gifts $8.04"], []}} =
             rows(ctx.conn)

    view = open(ctx.conn, path)
    view |> form("#edit") |> render_change(%{"edit" => %{"splits_drop" => ["0", "1"]}})
    view |> form("#edit") |> render_submit()
    assert %{"−$12.00" => {_, ["Other"], []}} = rows(ctx.conn)
    assert open(ctx.conn, path) |> query(".split") |> Enum.empty?()

    undo = fn -> ctx.conn |> open("/transactions") |> element("#undo") |> render_click() end
    undo.()

    assert %{"−$12.00" => {_, ["Other $2.96", "Fun $1.00", "Gifts $8.04"], []}} =
             rows(ctx.conn)
  end

  describe "applying a Rule to past Transactions can be undone at once" do
    defp undo(conn), do: conn |> open("/transactions") |> element("#undo") |> render_click()

    test "with all that it set, and the Rule stays for new ones", ctx do
      add_rule(ctx.conn, merchant: "Zorblax", tags_text: "first", splits: [{"Fun", "50"}])
      for amount <- ["-10", "-20"], do: buy(ctx, "Zorblax", amount: amount)
      buy(ctx, "Zorblax", amount: "20")
      connect(ctx)
      before = rows(ctx.conn)

      [path] = rule_paths(ctx.conn)

      rule = [
        category: "Gifts",
        new_name: "The Z",
        tags_text: "odd",
        splits: [{"Groceries", "25"}]
      ]

      ctx.conn |> preview(path, rule) |> save(:past)

      assert rows(ctx.conn)["−$10.00"] ==
               {"The Z", ["Gifts $2.50", "Groceries $2.50", "Fun $5.00"], ["odd"]}

      assert undo(ctx.conn) =~ "Undone."
      assert rows(ctx.conn) == before
      buy(ctx, "Zorblax", amount: "-40")
      sync_now(ctx)
      now = rows(ctx.conn)
      assert Map.take(now, Map.keys(before)) == before

      assert {"The Z", ["Gifts $10.00", "Groceries $10.00", "Fun $20.00"], ["odd"]} =
               now["−$40.00"]
    end

    test "also when a Category from before was deleted meanwhile", ctx do
      category = add_category(ctx.conn, name: "Oddities")
      rule = [merchant: "Zorblax", category: "Oddities", splits: [{"Oddities", "50"}]]
      add_rule(ctx.conn, rule)
      buy(ctx, "Zorblax", amount: "-10")
      connect(ctx)
      [path] = rule_paths(ctx.conn)

      ctx.conn
      |> preview(path, category: "Gifts", splits: [{"Groceries", "50"}])
      |> save(:past)

      view = open(ctx.conn, category <> "/delete")
      view |> form("#delete", delete: %{to: option(view, "Fun")}) |> render_submit()
      undo(ctx.conn)
      assert %{"−$10.00" => {_, ["Fun $5.00", "Fun $5.00"], _}} = rows(ctx.conn)
    end
  end

  test "in a Manual Account the typed name stays, and splits can be corrected", ctx do
    rule = [text: "zorblax", new_name: "The Z", tags_text: "odd", splits: [{"Fun", "25"}]]
    add_rule(ctx.conn, rule)
    wallet = add_account(ctx.conn)
    path = add_transaction(ctx.conn, wallet, description: "Zorblax", amount: "8")

    assert rows(ctx.conn) ==
             %{"−$8.00" => {"Zorblax", ["Other $6.00", "Fun $2.00"], ["odd"]}}

    view = open(ctx.conn, path)

    assert view |> query("#transaction [name*=tags_text]") |> LazyHTML.attribute("value") == [
             "odd"
           ]

    fields = %{edit: %{splits: %{"0" => %{amount_text: "3"}}}}
    view |> form("#transaction", transaction: fields) |> render_submit()

    assert rows(ctx.conn) ==
             %{"−$8.00" => {"Zorblax", ["Other $5.00", "Fun $3.00"], ["odd"]}}
  end

  test "a refund goes along with what it pays back, in the preview too", ctx do
    buy(ctx, "Zorblax", amount: "-10")
    buy(ctx, "Zorblax", amount: "10")
    connect(ctx)

    view = preview(ctx.conn, merchant: "Zorblax", direction: "debit", splits: [{"Fun", "50"}])
    assert view |> query("#preview") |> text() =~ "matches 1 past Transaction. 2 would change"
    save(view, :past)

    halves = ["Other $5.00", "Fun $5.00"]
    assert %{"−$10.00" => {_, ^halves, _}, "+$10.00" => {_, ^halves, _}} = rows(ctx.conn)
  end

  test "nobody else can see a User's Rules, and they do nothing to others", ctx do
    add_rule(ctx.conn, text: "secretshop", category: "Gifts")
    [path] = rule_paths(ctx.conn)

    ben = sign_in(ctx.app, "ben")
    refute shown(ben, "/rules") =~ "secretshop"
    assert_error_sent 404, fn -> get(ben, path) end

    # Nor by sending what the page never offers
    "/rules/" <> id = path
    view = open(ben, "/rules")
    Process.flag(:trap_exit, true)
    assert catch_exit(render_click(view, "delete", %{"id" => id}))
    view = open(ben, "/rules")
    assert catch_exit(render_click(view, "move", %{"id" => id, "way" => "up"}))
    assert rule_paths(ctx.conn) == [path]

    add_transaction(ben, add_account(ben), description: "Secretshop", amount: "5")
    assert %{"−$5.00" => {_, ["Other"], []}} = rows(ben)

    # Another's Account isn't one to match either.
    [_, account] = Regex.run(~r"/accounts/(.+)", add_account(ctx.conn))
    view = open(ben, "/rules/new")
    params = %{"account_id" => account, "category_id" => option(view, "Gifts")}
    assert catch_exit(render_submit(view, "preview", %{"rule" => params}))
  end

  test "a Rule says something, and something that can be", ctx do
    said = fn fields -> ctx.conn |> preview(fields) |> query("#rule .error") |> texts() end
    gifts = {:category, "Gifts"}

    assert said.([]) == ["Fill in at least one thing it should match", "Choose what to change"]
    assert said.([gifts, min_text: "x"]) |> hd() =~ "Write an amount like"

    assert said.([gifts, min_text: "5", max_text: "4"]) == [
             "Write at least as much as the lowest amount"
           ]

    assert said.(text: "a", splits: [{"Fun", "101"}]) |> hd() =~ "from 1 to 100"

    assert said.(text: "a", splits: [{"Fun", "60"}, {"Gifts", "41"}]) == [
             "The parts come to more than 100 percent"
           ]
  end

  test "changing and deleting a Rule, and a Category it uses", ctx do
    category = add_category(ctx.conn, name: "Oddities")
    rule = [merchant: "Zorblax", category: "Oddities", splits: [{"Oddities", "50"}]]
    add_rule(ctx.conn, rule)
    buy(ctx, "Zorblax", amount: "-10")
    connect(ctx)
    assert %{"−$10.00" => {_, ["Oddities $5.00", "Oddities $5.00"], _}} = rows(ctx.conn)

    view = open(ctx.conn, category <> "/delete")
    view |> form("#delete", delete: %{to: option(view, "Fun")}) |> render_submit()
    assert %{"−$10.00" => {_, ["Fun $5.00", "Fun $5.00"], _}} = rows(ctx.conn)
    refute shown(ctx.conn, "/rules") =~ "Oddities"

    [path] = rule_paths(ctx.conn)
    ctx.conn |> preview(path, merchant: "Quuxly") |> save(:new)
    assert shown(ctx.conn, "/rules") =~ "the merchant is “Quuxly”"

    view = open(ctx.conn, "/rules")
    view |> element("[aria-label='Delete Rule 1']") |> render_click()
    assert rule_paths(ctx.conn) == []
    assert %{"−$10.00" => {_, ["Fun $5.00", "Fun $5.00"], _}} = rows(ctx.conn)
    buy(ctx, "Quuxly", amount: "-20")
    sync_now(ctx)
    assert %{"−$20.00" => {_, ["Other"], _}} = rows(ctx.conn)
  end
end
