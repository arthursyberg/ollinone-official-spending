defmodule Spending.CategoriesTest do
  @moduledoc "The household's one list of Categories, and using it on Transactions."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    %{app: app, ana: sign_in(app, "ana"), ben: sign_in(app, "ben")}
  end

  # The names in one part of the Categories page.
  defp names(conn, part \\ "#categories") do
    {:ok, view, _} = live(conn, "/categories")
    texts(render(view), part <> " .category")
  end

  # The names offered for a new Transaction.
  defp offered(conn, account) do
    {:ok, view, _} = live(conn, account <> "/transactions/new")
    texts(render(view), "#transaction option")
  end

  defp category_of(conn, transaction) do
    {:ok, view, _} = live(conn, transaction)
    texts(render(view), "#transaction option[selected]")
  end

  defp texts(html, selector) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.text() |> String.split() |> Enum.join(" ")))
  end

  defp click(conn, label) do
    {:ok, view, _} = live(conn, "/categories")
    view |> element(~s(button[aria-label="#{label}"])) |> render_click()
  end

  defp delete_category(conn, category, to) do
    {:ok, view, _} = live(conn, category <> "/delete")
    view |> form("#delete", delete: %{to: option(view, to)}) |> render_submit()
  end

  test "a new User finds ready-made ones with subcategories", %{ana: ana} do
    names = names(ana)

    for name <- ["Housing", "Groceries", "Eating out", "Coffee", "Other"],
        do: assert(name in names)

    assert "Eating out › Coffee" in offered(ana, add_account(ana))
  end

  test "one that a User adds is there for the whole household", %{ana: ana, ben: ben} do
    add_category(ana, name: "Sailing", color: "2", icon: "plane")
    add_category(ben, name: "Harbor fees", parent: "Sailing")

    for conn <- [ana, ben] do
      assert "Sailing" in names(conn)
      assert "Sailing › Harbor fees" in offered(conn, add_account(conn))
    end
  end

  test "it needs a name, a color and an icon from the App's set", %{ana: ana} do
    {:ok, view, _} = live(ana, "/categories/new")
    html = view |> form("#category", category: %{name: " "}) |> render_submit()
    assert html =~ "Fill this in"
    assert html =~ "Choose a color"
    assert html =~ "Choose an icon"

    for {field, value} <- [{"color", "8"}, {"color", "red"}, {"icon", "skull"}] do
      fields = Map.put(%{"name" => "Odd", "color" => "1", "icon" => "gift"}, field, value)
      assert render_submit(view, "save", %{"category" => fields}) =~ "Choose a"
    end

    refute "Odd" in names(ana)
  end

  test "subcategories have none of their own", %{ana: ana} do
    coffee = category_id(ana, "Eating out › Coffee")
    {:ok, view, _} = live(ana, "/categories/new")

    for parent <- [coffee, Ecto.UUID.generate(), "nonsense"] do
      fields = %{"name" => "Beans", "color" => "1", "icon" => "gift", "parent_id" => parent}
      assert render_submit(view, "save", %{"category" => fields}) =~ "Choose one from the list"
    end

    refute "Beans" in names(ana)
  end

  test "only the User who added one can change or delete it", %{ana: ana, ben: ben} do
    category = add_category(ana, name: "Sailing")

    {:ok, view, _} = live(ana, category)
    view |> form("#category", category: %{name: "Boats"}) |> render_submit()
    assert "Boats" in names(ben)
    refute "Sailing" in names(ben)

    housing = "/categories/" <> category_id(ana, "Housing")

    # Everyone sees them, so it says no rather than that there is nothing.
    for {conn, path} <- [{ben, category}, {ana, housing}], path <- [path, path <> "/delete"] do
      assert {403, _, html} = assert_error_sent(403, fn -> get(conn, path) end)
      assert html =~ "This isn&#39;t yours to change", path
    end

    for id <- ["nonsense", Ecto.UUID.generate()], path <- ["/categories/#{id}"] do
      for path <- [path, path <> "/delete"],
          do: assert_error_sent(404, fn -> get(ana, path) end)
    end

    {:ok, view, _} = live(ben, "/categories")
    refute has_element?(view, ~s(a[href="#{category}"]))
    {:ok, view, _} = live(ana, "/categories")
    assert has_element?(view, ~s(a[href="#{category}"]))
  end

  test "a page can't be made to change another Category than the one it shows", ctx do
    %{ana: ana, ben: ben} = ctx
    id = ana |> add_category(name: "Sailing") |> Path.basename()
    bens = add_category(ben, name: "Chess")

    {:ok, view, _} = live(ben, bens)
    fields = %{"id" => id, "name" => "Taken", "color" => "1", "icon" => "gift"}
    render_submit(view, "save", %{"id" => id, "category" => fields})
    {:ok, view, _} = live(ben, bens <> "/delete")
    to = option(view, "Other")
    render_submit(view, "delete", %{"id" => id, "delete" => %{"id" => id, "to" => to}})

    assert "Sailing" in names(ana)
    refute "Taken" in names(ana)
  end

  test "a Transaction shows the Category its User gave it, which can change", %{ana: ana} do
    account = add_account(ana)
    transaction = add_transaction(ana, account, description: "Latte", category: "Eating out")

    {:ok, view, _} = live(ana, "/transactions")
    assert texts(render(view), "#transactions .category") == ["Eating out"]

    {:ok, view, _} = live(ana, transaction)

    view
    |> form("#transaction",
      transaction: %{edit: %{category_id: option(view, "Eating out › Coffee")}}
    )
    |> render_submit()

    assert category_of(ana, transaction) == ["Eating out › Coffee"]
    {:ok, view, _} = live(ana, account)
    assert texts(render(view), "#transactions .category") == ["Coffee"]

    {:ok, view, _} = live(ana, transaction)
    view |> form("#transaction", transaction: %{edit: %{category_id: ""}}) |> render_submit()
    {:ok, view, _} = live(ana, account)
    # It is Spending's to choose again.
    assert texts(render(view), "#transactions .category") == ["Other"]
  end

  test "deleting one moves everyone's Transactions where its User says", ctx do
    %{ana: ana, ben: ben} = ctx
    category = add_category(ana, name: "Sailing")
    mine = add_transaction(ana, add_account(ana), category: "Sailing")
    account = add_account(ben, name: "Secret wallet")
    bens = add_transaction(ben, account, description: "Violin", category: "Sailing")
    other = add_transaction(ben, account, description: "Bread", category: "Groceries")

    {:ok, view, html} = live(ana, category <> "/delete")
    refute html =~ "Violin"
    refute html =~ "Secret wallet"
    refute "Sailing" in texts(html, "option")

    # It has to be said where they go.
    assert view |> form("#delete", delete: %{to: ""}) |> render_submit() =~
             "Choose one from the list"

    for to <- [Path.basename(category), Ecto.UUID.generate(), "nonsense"] do
      assert render_submit(view, "delete", %{"delete" => %{"to" => to}}) =~
               "Choose one from the list"
    end

    assert "Sailing" in names(ben)

    delete_category(ana, category, "Gifts › Presents")
    refute "Sailing" in names(ben)
    assert category_of(ana, mine) == ["Gifts › Presents"]
    assert category_of(ben, bens) == ["Gifts › Presents"]
    assert category_of(ben, other) == ["Groceries"]
  end

  test "the page for deleting is the same whether or not others use it", %{ana: ana, ben: ben} do
    category = add_category(ana, name: "Sailing")
    page = fn -> ana |> live(category <> "/delete") |> elem(1) |> element("main") |> render() end
    before = page.()
    add_transaction(ben, add_account(ben), category: "Sailing")
    assert page.() == before
  end

  test "others' subcategories stay when the Category they were in is deleted", ctx do
    category = add_category(ctx.ana, name: "Sailing")
    add_category(ctx.ben, name: "Harbor fees", parent: "Sailing")
    delete_category(ctx.ana, category, "Other")
    assert "Harbor fees" in offered(ctx.ben, add_account(ctx.ben))
  end

  test "a Category deleted while a form offers it is refused, and says so", ctx do
    category = add_category(ctx.ana, name: "Sailing")
    account = add_account(ctx.ben)
    {:ok, view, _} = live(ctx.ben, account <> "/transactions/new")
    sailing = option(view, "Sailing")
    delete_category(ctx.ana, category, "Other")

    fields = %{description: "Rope", amount_text: "5", edit: %{category_id: sailing}}
    html = view |> form("#transaction", transaction: fields) |> render_submit()
    assert html =~ "Choose one from the list"
    refute "Sailing" in texts(html, "option")
  end

  test "a User hides ready-made ones for themselves only", %{ana: ana, ben: ben} do
    account = add_account(ana)
    transaction = add_transaction(ana, account, category: "Eating out › Coffee")

    click(ana, "Hide Coffee")
    refute "Coffee" in names(ana)
    assert "Coffee" in names(ana, "#hidden")
    refute "Eating out › Coffee" in offered(ana, account)
    assert "Eating out › Coffee" in offered(ben, add_account(ben))

    # What already has it keeps it.
    assert category_of(ana, transaction) == ["Eating out › Coffee"]

    click(ana, "Show Coffee")
    assert "Eating out › Coffee" in offered(ana, account)
  end

  test "hiding one hides what is in it", %{ana: ana} do
    account = add_account(ana)
    click(ana, "Hide Eating out")
    refute Enum.any?(offered(ana, account), &(&1 =~ "Eating out"))
    refute "Coffee" in names(ana)
    click(ana, "Show Eating out")
    assert "Eating out › Coffee" in offered(ana, account)
  end

  test "a User can still change their own one in a Category they hid", %{ana: ana} do
    category = add_category(ana, name: "Bakery", parent: "Eating out")
    click(ana, "Hide Eating out")
    {:ok, view, _} = live(ana, "/categories")
    assert has_element?(view, ~s(#hidden a[href="#{category}"]))
  end

  test "one that a User added can't be hidden", %{ana: ana, ben: ben} do
    category = add_category(ana, name: "Sailing")
    {:ok, view, _} = live(ben, "/categories")
    refute has_element?(view, ~s(button[aria-label="Hide Sailing"]))
    Process.flag(:trap_exit, true)

    hide = fn id ->
      {:ok, view, _} = live(ben, "/categories")
      {{error, _stack}, _call} = catch_exit(render_click(view, "hide", %{"id" => id}))
      Plug.Exception.status(error)
    end

    assert hide.(Path.basename(category)) == 403
    assert hide.(Ecto.UUID.generate()) == 404
    assert "Sailing" in names(ben)
  end
end
