defmodule Spending.ReceiptsKeptTest do
  @moduledoc "Receipts stay with a purchase that settles, is a duplicate, or comes back."
  use SpendingWeb.PendingCase, async: true
  import SpendingWeb.ReceiptCase
  import SpendingWeb.ReconnectCase, only: [accounts: 1, disconnect: 1, erase: 2, renew: 1]

  test "when a Pending one settles under another id, with a tip", ctx do
    id = hold(ctx, "Corner Bistro", "-20")
    connect(ctx)
    attach(ctx.conn, page(ctx.conn, "Corner Bistro"), png())
    settle_as(ctx, id, amount: "-24")
    sync(ctx)
    assert [%{pending: false, amount: "-$24.00", path: path}] = rows(ctx.conn)
    assert contents(ctx.conn, path) == [png()]
    assert files(ctx.app) == [png()]

    # Undoing what was changed before it settled takes nothing else back.
    undo(ctx.conn)
    assert files(ctx.app) == []
  end

  test "when the bank had dropped it for a while", ctx do
    id = hold(ctx, "Corner Bistro", "-20")
    connect(ctx)
    attach(ctx.conn, page(ctx.conn, "Corner Bistro"), png())
    remove(ctx, id)
    sync(ctx)
    assert rows(ctx.conn) == []
    buy(ctx, "Corner Bistro", amount: "-23")
    sync_after(ctx, day: 1)
    assert contents(ctx.conn, page(ctx.conn, "Corner Bistro")) == [png()]
  end

  describe "when it may have settled as either of two" do
    setup ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      attach(ctx.conn, page(ctx.conn, "Corner Bistro"), png("pending"))
      settle_as(ctx, id, amount: "-24")
      buy(ctx, "Corner Bistro", amount: "-20")
      unsure(ctx, [2])
      [came] = for %{amount: "-$24.00", path: path} <- rows(ctx.conn), do: path
      TestClock.advance(ctx.app.clock, minute: 1)
      attach(ctx.conn, came, png("settled"))
      Map.put(ctx, :came, came)
    end

    defp same(ctx, path) do
      view = open(ctx.conn, "/review")

      view
      |> element("[phx-click=same][phx-value-came='#{Path.basename(path)}']")
      |> render_click()

      [gone] = for %{amount: "-$24.00", path: path} <- rows(ctx.conn), do: path
      gone
    end

    test "both have theirs on the one it is, and undo gives each its own back", ctx do
      gone = same(ctx, ctx.came)
      assert contents(ctx.conn, gone) == [png("pending"), png("settled")]
      undo(ctx.conn)
      assert contents(ctx.conn, gone) == [png("pending")]
      assert contents(ctx.conn, ctx.came) == [png("settled")]
      assert length(files(ctx.app)) == 2
    end

    test "one taken away after that comes back to where it was", ctx do
      gone = same(ctx, ctx.came)
      take_away(ctx.conn, gone, 2)
      assert contents(ctx.conn, gone) == [png("pending")]
      undo(ctx.conn)
      assert contents(ctx.conn, gone) == [png("pending"), png("settled")]
    end
  end

  test "when the bank first says too little to be sure, and then enough", ctx do
    id = hold(ctx, "Corner Bistro", "-20")
    connect(ctx)
    attach(ctx.conn, page(ctx.conn, "Corner Bistro"), png("pending"))
    settle_as(ctx, id)
    leaving_out(ctx, [], "Some of it is missing")
    sync_now(ctx)
    assert questions(ctx.conn) == [1]
    [came] = for %{pending: false, path: path} <- rows(ctx.conn), do: path
    TestClock.advance(ctx.app.clock, minute: 1)
    attach(ctx.conn, came, png("settled"))

    sync(ctx)
    assert [%{pending: false, path: path}] = rows(ctx.conn)
    assert contents(ctx.conn, path) == [png("pending"), png("settled")]
  end

  test "when its Account comes back under new ids, until that is deleted", ctx do
    for {name, days} <- [{"Bakery", 3}, {"Bookshop", 9}, {"Kettle", 20}, {"Rent", 30}],
        do: buy(ctx, name, amount: "-#{days}", on: day(ctx, days))

    connect(ctx)
    attach(ctx.conn, page(ctx.conn, "Kettle"), png())
    disconnect(ctx)
    assert contents(ctx.conn, page(ctx.conn, "Kettle")) == [png()]
    ctx = renew(ctx)
    connect(ctx)
    assert [{_, account}] = accounts(ctx.conn)
    assert length(rows(ctx.conn)) == 4
    assert contents(ctx.conn, page(ctx.conn, "Kettle")) == [png()]
    erase(ctx, account)
    assert files(ctx.app) == []
  end

  defp day(ctx, days),
    do: ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-days)
end
