defmodule Spending.ReceiptFilesTest do
  @moduledoc "The files of receipts go when those do, whatever fails halfway."
  use SpendingWeb.AppCase, async: true
  import SpendingWeb.ReceiptCase

  setup do
    # Pages may go down with what fails.
    Process.flag(:trap_exit, true)
    app = start_spending()
    conn = sign_in(app, "ana")
    account = add_account(conn)
    path = add_transaction(conn, account, description: "Kettle", amount: "40")
    %{app: app, conn: conn, account: account, path: path}
  end

  defp delete_account(ctx) do
    {:ok, view, _} = live(ctx.conn, ctx.account <> "/delete")
    view |> element("button", "Delete") |> render_click()
  end

  defp restart(ctx) do
    stop_spending(ctx.app)
    app = start_spending(database: ctx.app.database, hub: ctx.app.hub)
    %{ctx | app: app, conn: sign_in(app, "ana")}
  end

  test "deleting a Transaction or an Account deletes them", ctx do
    attach(ctx.conn, ctx.path, png("a"))
    other = add_transaction(ctx.conn, ctx.account, description: "Lamp")
    attach(ctx.conn, other, png("b"))
    take_away(ctx.conn, other)
    elsewhere = add_transaction(ctx.conn, add_account(ctx.conn, name: "Other"))
    attach(ctx.conn, elsewhere, png("c"))

    {:ok, view, _} = live(ctx.conn, ctx.path)
    view |> element("button.delete") |> render_click()
    # Until then, it can be undone.
    attach(ctx.conn, other, png("d"))
    refute png("a") in files(ctx.app)
    delete_account(ctx)
    assert files(ctx.app) == [png("c")]
    assert contents(ctx.conn, elsewhere) == [png("c")]
  end

  test "one that can't be kept leaves nothing", ctx do
    File.mkdir_p!(ctx.app.receipts)
    File.chmod!(ctx.app.receipts, 0o500)
    assert attach(ctx.conn, ctx.path, png()) =~ "couldn&#39;t be kept"
    assert receipts(ctx.conn, ctx.path) == []
    File.chmod!(ctx.app.receipts, 0o700)
    assert attach(ctx.conn, ctx.path, png()) =~ "Photo"
    assert files(ctx.app) == [png()]
  end

  test "nor does one whose file is there when the database fails", ctx do
    sql = "ALTER TABLE receipts ADD CONSTRAINT broken CHECK (false)"
    TestDatabase.query!(ctx.app.database, sql)
    catch_exit(attach(ctx.conn, ctx.path, png()))
    until(fn -> files(ctx.app) == [] end)
    assert receipts(ctx.conn, ctx.path) == []
  end

  test "a file that can't be deleted goes later", ctx do
    attach(ctx.conn, ctx.path, png())
    File.chmod!(ctx.app.receipts, 0o500)
    delete_account(ctx)
    assert_error_sent(404, fn -> get(ctx.conn, ctx.path) end)
    assert files(ctx.app) == [png()]
    File.chmod!(ctx.app.receipts, 0o700)
    TestClock.advance(ctx.app.clock, hour: 1)
    until(fn -> files(ctx.app) == [] end)
  end

  test "a stop before that leaves it to the next start, also for a whole User", ctx do
    attach(ctx.conn, ctx.path, png("a"))
    ben = sign_in(ctx.app, "ben")
    path = add_transaction(ben, add_account(ben))
    attach(ben, path, png("b"))
    # Until User Deletion is there. Whatever deletes the rows, the files follow.
    TestDatabase.query!(ctx.app.database, "DELETE FROM users WHERE username = 'ben'")
    assert length(files(ctx.app)) == 2

    ctx = restart(ctx)
    until(fn -> files(ctx.app) == [png("a")] end)
    assert contents(ctx.conn, ctx.path) == [png("a")]
  end

  test "one whose file is lost is a 404, and can be taken away", ctx do
    attach(ctx.conn, ctx.path, png())
    [receipt] = receipts(ctx.conn, ctx.path)
    File.rm_rf!(ctx.app.receipts)
    assert_error_sent(404, fn -> get(ctx.conn, receipt) end)
    take_away(ctx.conn, ctx.path)
    assert receipts(ctx.conn, ctx.path) == []
  end
end
