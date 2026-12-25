defmodule Spending.EditTransactionsTest do
  @moduledoc "What a User changes about Transactions: names, Categories, tags and notes, and undoing it."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    checking = StandInSimpleFIN.add_account(app.simplefin, bank, balance: "1000")
    %{app: app, simplefin: app.simplefin, checking: checking, ana: sign_in(app, "ana")}
  end

  # Connects with these in the bank, the newest first, each a dollar and a day older.
  defp bring_in(ctx, descriptions) do
    today = ctx.app.clock |> TestClock.now() |> DateTime.to_date()

    for {description, n} <- Enum.with_index(descriptions) do
      fields = if is_binary(description), do: [description: description], else: description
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

  defp texts(view, selector),
    do:
      view
      |> query(selector)
      |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))

  defp names(conn, path \\ "/transactions"),
    do: conn |> once(path) |> texts("#transactions a b:first-child")

  # Each row's name, chosen Category and tags. The names here give only unsure
  # guesses, which are marked and left out.
  defp rows(conn) do
    view = open(conn, "/transactions")

    for row <- query(view, "#transactions li") do
      guessed = Enum.any?(LazyHTML.query(row, ".to-review"))

      for part <- ["a b:first-child", ".category", ".tag"],
          part != ".category" or not guessed,
          found <- LazyHTML.query(row, part),
          do: found |> LazyHTML.text() |> String.trim()
    end
  end

  defp page_of(conn, name) do
    view = open(conn, "/transactions")

    [path | _] =
      view |> query("#transactions a") |> Enum.filter(&(LazyHTML.text(&1) =~ name)) |> hrefs()

    path
  end

  defp hrefs(links), do: Enum.flat_map(links, &LazyHTML.attribute(&1, "href"))

  defp save(conn, path, fields) do
    view = open(conn, path)
    {category, fields} = Map.pop(Map.new(fields), :category)
    fields = if category, do: Map.put(fields, :category_id, option(view, category)), else: fields
    view |> form("#edit", edit: fields) |> render_submit()
  end

  defp ids(view, names) do
    for row <- query(view, "#transactions li"),
        [name] = Enum.map(LazyHTML.query(row, "a b:first-child"), &String.trim(LazyHTML.text(&1))),
        name in names,
        id <- row |> LazyHTML.query("input") |> LazyHTML.attribute("value"),
        do: id
  end

  # Selects the Transactions with those names and changes them all.
  defp change_all(view, names, fields) do
    select(view, names)
    {category, fields} = Map.pop(Map.new(fields), :category)
    fields = if category, do: Map.put(fields, :category_id, option(view, category)), else: fields
    view |> form("#bulk", bulk: fields) |> render_submit()
  end

  defp select(view, names),
    do: view |> form("#bulk") |> render_change(%{"ids" => ids(view, names)})

  defp undo(view), do: view |> element("#undo") |> render_click()

  test "bank codes are shown as readable names", ctx do
    readable = [
      {"SQ *BLUE BOTTLE COFFEE", "Blue Bottle Coffee"},
      {"TST* JOE'S PIZZA - 5TH AVE", "Joe's Pizza - 5th Ave"},
      {"POS DEBIT WHOLEFDS MKT 10234 SEATTLE WA", "Wholefds MKT"},
      {"PURCHASE AUTHORIZED ON 06/12 SHELL OIL 57444212 AUSTIN TX", "Shell Oil"},
      {"MCDONALD'S #4417 CHICAGO IL", "McDonald's"},
      {"CVS/PHARMACY #08123", "CVS/Pharmacy"},
      {"NETFLIX.COM 866-579-7172 CA", "Netflix.com"},
      {"AMZN Mktp US*2K3RT4Y12", "AMZN Mktp US"},
      {"7-ELEVEN 33211", "7-Eleven"},
      {"BANK OF THE WEST", "Bank of the West"},
      # What is readable, or means something, stays.
      {"Corner Market", "Corner Market"},
      {"FOREVER 21", "Forever 21"},
      {"CHECK 1234", "Check 1234"},
      {"000123456", "000123456"},
      {"ÉPICERIE DU COIN", "Épicerie Du Coin"}
    ]

    bring_in(ctx, Enum.map(readable, &elem(&1, 0)))
    assert names(ctx.ana) == Enum.map(readable, &elem(&1, 1))
  end

  test "the payee is the name if the bank sends one, and its own text can be seen", ctx do
    bring_in(ctx, [[description: "SQ *BLUBTL 0042 SF CA", payee: "Blue Bottle"]])
    assert names(ctx.ana) == ["Blue Bottle"]
    path = page_of(ctx.ana, "Blue Bottle")
    save(ctx.ana, path, name: "Coffee place")

    assert names(ctx.ana) == ["Coffee place"]
    view = open(ctx.ana, path)
    assert texts(view, "#bank") |> hd() =~ "SQ *BLUBTL 0042 SF CA"
    assert texts(view, "#bank") |> hd() =~ "−$1.00"
  end

  test "a rename applies to one or to all, and clearing it brings the bank's back", ctx do
    bring_in(ctx, ["SQ *BLUE BOTTLE", "SQ *BLUE BOTTLE 123", "Bakery", "BLUE BOTTLE"])
    path = page_of(ctx.ana, "Blue Bottle")

    save(ctx.ana, path, name: "Coffee")
    assert names(ctx.ana) == ["Coffee", "Blue Bottle", "Bakery", "Blue Bottle"]

    # On its own there is nothing to choose.
    refute has_element?(open(ctx.ana, path), "input[name='edit[all]']")
    save(ctx.ana, path, name: "")
    assert names(ctx.ana) == ["Blue Bottle", "Blue Bottle", "Bakery", "Blue Bottle"]

    save(ctx.ana, path, name: "Coffee", all: "true")
    assert names(ctx.ana) == ["Coffee", "Coffee", "Bakery", "Coffee"]
  end

  test "renaming all renames nobody else's", ctx do
    bring_in(ctx, ["Bakery"])
    ben = sign_in(ctx.app, "ben")
    add_transaction(ben, add_account(ben), description: "Bakery")
    account = add_account(ctx.ana)
    add_transaction(ctx.ana, account, description: "Bakery")

    [_, path] =
      ctx.ana |> once("/transactions") |> query("#transactions a") |> hrefs()

    save(ctx.ana, path, name: "Bread", all: "true")
    assert names(ctx.ana) == ["Bread", "Bread"]
    assert names(ben) == ["Bakery"]
  end

  test "a Category, tags and a note stay with it", ctx do
    bring_in(ctx, ["Bakery"])
    path = page_of(ctx.ana, "Bakery")

    save(ctx.ana, path,
      category: "Groceries",
      tags_text: " Holiday,rye  bread, holiday,, ",
      note: "For the picnic\nwith Ben"
    )

    assert rows(ctx.ana) == [["Bakery", "Groceries", "Holiday", "rye bread"]]
    view = open(ctx.ana, path)
    assert view |> element("#edit_note") |> render() =~ "For the picnic\nwith Ben"
    assert view |> element("#edit_tags_text") |> render() =~ ~s(value="Holiday, rye bread")

    save(ctx.ana, path, category: "Let Spending choose: Eating out", tags_text: "", note: "")
    assert rows(ctx.ana) == [["Bakery"]]
  end

  test "one in a Manual Account has tags and a note too", ctx do
    account = add_account(ctx.ana)
    path = add_transaction(ctx.ana, account, description: "Bread", edit: %{tags_text: "picnic"})
    assert rows(ctx.ana) == [["Bread", "picnic"]]

    view = open(ctx.ana, path)
    assert view |> element("#transaction_edit_0_tags_text") |> render() =~ "picnic"

    view
    |> form("#transaction", transaction: %{amount_text: "9", edit: %{note: "Rye"}})
    |> render_submit()

    assert ctx.ana |> once(path) |> element("textarea") |> render() =~ "Rye"
    assert rows(ctx.ana) == [["Bread", "picnic"]]

    ctx.ana |> once(account) |> undo()
    assert ctx.ana |> once(account) |> texts("#balance") == ["−$1.00"]
    refute ctx.ana |> once(path) |> element("textarea") |> render() =~ "Rye"
  end

  test "what is too long or not there is refused, and says so", ctx do
    bring_in(ctx, ["Bakery"])
    path = page_of(ctx.ana, "Bakery")
    long = &String.duplicate("a", &1)

    for fields <- [
          [name: long.(201)],
          [tags_text: long.(51)],
          [tags_text: String.duplicate("ab, ", 200)],
          [note: long.(2001)]
        ],
        do: assert(save(ctx.ana, path, fields) =~ "This is too long")

    for id <- ["nonsense", Ecto.UUID.generate()] do
      view = open(ctx.ana, path)
      assert render_submit(view, "save_edit", %{"edit" => %{"category_id" => id}}) =~ "Choose one"
      view = open(ctx.ana, "/transactions")
      select(view, ["Bakery"])

      assert view
             |> element("#bulk")
             |> render_submit(%{"bulk" => %{"category_id" => id}}) =~ "Choose one"
    end

    assert rows(ctx.ana) == [["Bakery"]]
  end

  test "a sync leaves every edit in place, and brings what the bank changed", ctx do
    %{simplefin: simplefin, ana: ana} = ctx
    # A Pending one comes with every answer.
    fields = [description: "SQ *BAKERY", amount: "-4", pending: true]
    id = StandInSimpleFIN.add_transaction(simplefin, ctx.checking, fields)
    StandInSimpleFIN.hold(simplefin)
    StandInSimpleFIN.release(simplefin, 1)
    view = open(ana, "/connections")
    token = StandInSimpleFIN.setup_token(simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> names(ana) == ["Bakery"] end)

    path = page_of(ana, "Bakery")
    fields = [name: "Bread", category: "Groceries", tags_text: "picnic", note: "Rye"]
    save(ana, path, fields)
    change_all(open(ana, "/transactions"), ["Bread"], add_tags: "june")

    changed = [description: "SQ *BAKERY 77", amount: "-5"]
    StandInSimpleFIN.change_transaction(simplefin, ctx.checking, id, changed)
    StandInSimpleFIN.release(simplefin)
    until(fn -> render(view) =~ "All your history is in" end)

    assert rows(ana) == [["Bread", "Groceries", "picnic", "june"]]
    view = open(ana, path)
    assert view |> texts("#bank") |> hd() =~ "SQ *BAKERY 77"
    assert view |> texts("#bank") |> hd() =~ "−$5.00"
    assert view |> element("textarea") |> render() =~ "Rye"

    # Undoing takes back only what the User did.
    view = open(ana, "/transactions")
    undo(view)
    assert rows(ana) == [["Bread", "Groceries", "picnic"]]
    assert ana |> once(path) |> texts("#bank") |> hd() =~ "−$5.00"
  end

  test "many are changed at once, and all of it is undone at once", ctx do
    bring_in(ctx, ["Bakery", "Market", "Cinema"])
    account = add_account(ctx.ana)
    add_transaction(ctx.ana, account, description: "Kiosk", category: "Fun")
    save(ctx.ana, page_of(ctx.ana, "Market"), tags_text: "old, keep", name: "Fair")
    before = [["Kiosk", "Fun"], ["Bakery"], ["Fair", "old", "keep"], ["Cinema"]]
    assert rows(ctx.ana) == before

    view = open(ctx.ana, "/transactions")

    html =
      change_all(view, ["Kiosk", "Bakery", "Fair"],
        category: "Let Spending choose",
        name: "Food",
        add_tags: "June, KEEP",
        remove_tags: "Old"
      )

    assert html =~ "3 Transactions changed"

    assert rows(ctx.ana) == [
             ["Food", "June", "KEEP"],
             ["Food", "June", "KEEP"],
             ["Food", "keep", "June"],
             ["Cinema"]
           ]

    # It is there on any page with them, and later.
    view = open(ctx.ana, "/transactions")
    assert view |> element("#undo") |> render() =~ "Undo the change to 3 Transactions"
    undo(view)
    assert rows(ctx.ana) == before
    refute has_element?(view, "#undo")
    refute ctx.ana |> once("/transactions") |> has_element?("#undo")
  end

  test "what isn't filled in stays as it is", ctx do
    bring_in(ctx, ["Bakery", "Market"])
    save(ctx.ana, page_of(ctx.ana, "Bakery"), category: "Fun", tags_text: "a", name: "Bread")
    view = open(ctx.ana, "/transactions")
    assert change_all(view, ["Bread", "Market"], %{}) =~ "Choose what to change"
    change_all(view, ["Bread", "Market"], category: "Groceries")
    assert rows(ctx.ana) == [["Bread", "Groceries", "a"], ["Market", "Groceries"]]
  end

  test "all that are shown can be selected at once", ctx do
    bring_in(ctx, ["Bakery", "Market"])
    view = open(ctx.ana, "/transactions")
    refute has_element?(view, "#bulk_add_tags")
    view |> element("button", "Select all") |> render_click()
    view |> form("#bulk", bulk: %{add_tags: "june"}) |> render_submit()
    assert rows(ctx.ana) == [["Bakery", "june"], ["Market", "june"]]
    view |> element("button", "Select all") |> render_click()
    view |> element("button", "Select none") |> render_click()
    refute has_element?(view, "#bulk_add_tags")
  end

  test "only the last change is undone, a rename of all included", ctx do
    bring_in(ctx, ["Bakery", "Bakery", "Market"])
    path = page_of(ctx.ana, "Bakery")
    save(ctx.ana, page_of(ctx.ana, "Market"), tags_text: "a")
    save(ctx.ana, path, name: "Bread", all: "true", note: "Rye")
    # Saving without a change is none.
    save(ctx.ana, path, %{})

    undo(once(ctx.ana, "/transactions"))
    assert rows(ctx.ana) == [["Bakery"], ["Bakery"], ["Market", "a"]]
    refute ctx.ana |> once(path) |> element("textarea") |> render() =~ "Rye"
    refute ctx.ana |> once("/transactions") |> has_element?("#undo")
  end

  test "undoing names a Transaction as its User does", ctx do
    bring_in(ctx, ["Market"])
    save(ctx.ana, page_of(ctx.ana, "Market"), name: "Fair")

    assert ctx.ana |> once("/transactions") |> element("#undo") |> render() =~
             "Undo the change to Fair"
  end

  test "undoing gives back a Category that was deleted since as the one it moved to", ctx do
    bring_in(ctx, ["Rope"])
    category = add_category(ctx.ana, name: "Sailing")
    path = page_of(ctx.ana, "Rope")
    save(ctx.ana, path, category: "Sailing")
    save(ctx.ana, path, category: "Groceries")

    view = open(ctx.ana, category <> "/delete")
    view |> form("#delete", delete: %{to: option(view, "Travel")}) |> render_submit()
    undo(once(ctx.ana, "/transactions"))
    assert rows(ctx.ana) == [["Rope", "Travel"]]
  end

  test "nobody else can see, change or undo any of it", ctx do
    bring_in(ctx, ["Bakery"])
    path = page_of(ctx.ana, "Bakery")
    save(ctx.ana, path, name: "Bread", tags_text: "secret")
    ben = sign_in(ctx.app, "ben")
    account = add_account(ben)
    bens = add_transaction(ben, account, description: "Violin")

    view = open(ben, "/transactions")
    # Only what is his own
    assert view |> element("#undo") |> render() =~ "Undo adding Violin"
    refute render(view) =~ "secret"
    assert_error_sent(404, fn -> get(ben, path) end)

    # Nor by a page made to.
    Process.flag(:trap_exit, true)
    view |> form("#bulk") |> render_change(%{"ids" => [Path.basename(path)]})

    catch_exit(view |> element("#bulk") |> render_submit(%{"bulk" => %{"add_tags" => "taken"}}))

    view = open(ben, bens)
    fields = %{"name" => "Taken", "transaction_id" => Path.basename(path)}
    render_submit(view, "save_edit", %{"id" => Path.basename(path), "edit" => fields})
    assert rows(ctx.ana) == [["Bread", "secret"]]
  end
end
