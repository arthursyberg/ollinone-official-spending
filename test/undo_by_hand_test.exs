defmodule Spending.UndoByHandTest do
  @moduledoc "Adding and deleting a Transaction in a Manual Account can be undone too."
  use SpendingWeb.AppCase, async: true
  import SpendingWeb.ReceiptCase

  setup do
    app = start_spending()
    conn = sign_in(app, "ana")
    account = add_account(conn, name: "Wallet", starting_balance: "100")
    %{app: app, conn: conn, account: account}
  end

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp names(view) do
    for row <-
          view
          |> render()
          |> LazyHTML.from_document()
          |> LazyHTML.query("#transactions a b:first-child"),
        do: LazyHTML.text(row)
  end

  defp balance(view), do: view |> element("#balance") |> render()
  defp take_back(view), do: view |> element("#undo") |> render_click()
  defp remove(conn, path), do: conn |> open(path) |> element("button.delete") |> render_click()

  test "one that was added goes again", ctx do
    add_transaction(ctx.conn, ctx.account, description: "Kettle", amount: "40")
    view = open(ctx.conn, ctx.account)
    assert view |> element("#undo") |> render() =~ "Undo adding Kettle"
    take_back(view)
    assert names(view) == []
    assert balance(view) =~ "$100.00"
    refute has_element?(view, "#undo")
  end

  test "one that was deleted comes back as it was", ctx do
    fields = [description: "Kettle", amount: "40", category: "Gifts"]
    path = add_transaction(ctx.conn, ctx.account, fields)

    ctx.conn
    |> open(path)
    |> form("#transaction", transaction: %{edit: %{tags_text: "home", note: "For Ben"}})
    |> render_submit()

    attach(ctx.conn, path, png())
    remove(ctx.conn, path)
    view = open(ctx.conn, ctx.account)
    assert names(view) == []
    assert balance(view) =~ "$100.00"
    assert_error_sent(404, fn -> get(ctx.conn, path) end)
    assert view |> element("#undo") |> render() =~ "Undo deleting Kettle"

    take_back(view)
    assert names(view) == ["Kettle"]
    assert balance(view) =~ "$60.00"
    page = ctx.conn |> open(path) |> render()
    for text <- ["home", "For Ben"], do: assert(page =~ text)
    assert ctx.conn |> open("/transactions") |> render() =~ "Gifts"
    assert contents(ctx.conn, path) == [png()]
  end

  test "it is gone for good with the next change", ctx do
    path = add_transaction(ctx.conn, ctx.account, description: "Kettle")
    attach(ctx.conn, path, png())
    remove(ctx.conn, path)
    assert files(ctx.app) == [png()]
    add_transaction(ctx.conn, ctx.account, description: "Lamp")
    assert files(ctx.app) == []

    rows =
      TestDatabase.query!(ctx.app.database, "SELECT description FROM transactions")

    assert rows == [["Lamp"]]
    view = open(ctx.conn, ctx.account)
    take_back(view)
    assert names(view) == []
  end

  test "whoever it is shared with sees neither it nor a way to undo it", ctx do
    ben = sign_in(ctx.app, "ben")
    share(ctx.conn, ctx.account, "ben")
    path = add_transaction(ctx.conn, ctx.account, description: "Kettle", amount: "40")
    remove(ctx.conn, path)
    view = open(ben, ctx.account)
    assert names(view) == []
    refute has_element?(view, "#undo")
    ctx.conn |> open(ctx.account) |> take_back()
    until(fn -> names(view) == ["Kettle"] end)
  end
end
