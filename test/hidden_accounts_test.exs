defmodule Spending.HiddenAccountsTest do
  @moduledoc "A Hidden purchase stays Hidden when its Account comes back under another id."
  use SpendingWeb.ReconnectCase, async: true
  import SpendingWeb.Traces

  @words ["Ring Shop", "ZQX", "90.00"]

  setup ctx do
    TestClock.set(ctx.app.clock, ~U[2026-06-15 12:00:00.000000Z])
    StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, balance: "500")
    history(ctx)
    buy(ctx, "ZQX RING SHOP", amount: "-90", on: ago(ctx, 4))
    connect(ctx)
    ben = sign_in(ctx.app, "ben")
    [{_, joint}] = accounts(ctx.conn)
    share(ctx.conn, joint, "ben")
    Map.merge(ctx, %{ben: ben, joint: joint})
  end

  defp hide(ctx, path) do
    ctx.conn |> once(path) |> form("#edit", edit: %{hidden: "true"}) |> render_submit()
  end

  test "that is recognised", ctx do
    hide(ctx, transaction(ctx.conn, "Ring Shop"))
    disconnect(ctx)
    before = everything(ctx.ben)
    ctx = renew(ctx)
    connect(ctx)
    assert [{_, joint}] = accounts(ctx.conn)
    assert joint == ctx.joint
    assert_no_trace(ctx.ben, @words)
    assert length(transactions(ctx.ben)) == 5
    # The page says that it updates again, and the rest is as it was.
    [was, is] =
      for seen <- [before, everything(ctx.ben)],
          do: Map.reject(seen, fn {path, _} -> String.starts_with?(path, joint) end)

    assert_same(was, is)
  end

  describe "of which it is asked" do
    # Another name, but the same Transactions
    defp come_back(ctx) do
      disconnect(ctx)
      ctx = renew(ctx, name: "Everyday")
      connect(ctx)
      [{"Everyday", new}] = accounts(ctx.conn, "/review")
      {ctx, new}
    end

    defp copies(conn) do
      for link <- conn |> once("/transactions") |> render() |> query("#transactions a"),
          text(link) =~ "Ring Shop",
          do: link |> LazyHTML.attribute("href") |> hd()
    end

    test "even if the new one is shared before it is answered", ctx do
      hide(ctx, transaction(ctx.conn, "Ring Shop"))
      {ctx, new} = come_back(ctx)
      share(ctx.conn, new, "ben")
      assert_no_trace(ctx.ben, @words)
      assert length(copies(ctx.conn)) == 2

      ctx.conn |> once(new) |> element("button", "It's the same") |> render_click()
      assert_no_trace(ctx.ben, @words)
      assert length(copies(ctx.conn)) == 1
      sync_now(ctx)
      assert_no_trace(ctx.ben, @words)
    end

    test "or if the one in the new Account is hidden", ctx do
      {ctx, new} = come_back(ctx)
      share(ctx.conn, new, "ben")
      # Which of the two it is doesn't matter.
      open = watch(ctx.ben)
      hide(ctx, hd(copies(ctx.conn)))
      assert_told(open, @words)
      assert_no_trace(ctx.ben, @words)
      ctx.conn |> once(new) |> element("button", "It's the same") |> render_click()
      assert_no_trace(ctx.ben, @words)
      assert length(transactions(ctx.ben)) == 5
    end
  end
end
