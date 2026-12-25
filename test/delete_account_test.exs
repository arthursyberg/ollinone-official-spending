defmodule Spending.DeleteAccountTest do
  @moduledoc "Deleting an Account, for good."
  use SpendingWeb.ReconnectCase, async: true

  describe "deleting an Account" do
    test "asks first, then no sync brings it back, nor a new token", ctx do
      history(ctx)
      other = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Savings")
      buy(%{ctx | account: other}, "Interest", amount: "2")
      connect(ctx)
      [{"Checking", path}, savings] = Enum.sort(accounts(ctx.conn))
      transaction = transaction(ctx.conn, "Bookshop")
      erase(ctx, path)

      gone = fn ->
        assert accounts(ctx.conn) == [savings]
        assert [{"Interest", _}] = transactions(ctx.conn)
        refute shown(ctx.conn, "/connections") =~ "Checking"
        assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, path) end
        assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, transaction) end
      end

      gone.()
      buy(ctx, "Bakery")
      sync_now(ctx)
      gone.()
      disconnect(ctx)
      connect(ctx)
      gone.()
      assert shown(ctx.conn, "/connections") =~ "1 Account, 1 Transaction"
    end

    test "after it came under another id keeps both away", ctx do
      history(ctx)
      first = ctx.account
      connect(ctx)
      disconnect(ctx)
      ctx = renew(ctx)
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      erase(ctx, path)
      sync_now(ctx)
      assert accounts(ctx.conn) == []
      StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, id: first)
      sync_now(ctx)
      assert accounts(ctx.conn) == []
    end

    test "during a sync holds too", ctx do
      history(ctx)
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      StandInSimpleFIN.hold(ctx.simplefin)
      before = asked(ctx)
      view = open(ctx.conn, "/connections")
      view |> element("button", "Sync now") |> render_click()
      until(fn -> asked(ctx) > before end)
      erase(ctx, path)
      StandInSimpleFIN.release(ctx.simplefin)
      settle(ctx)
      assert accounts(ctx.conn) == []
    end

    test "works for a Manual one, and only for who has it", ctx do
      path = add_account(ctx.conn, name: "Wallet")
      ben = sign_in(ctx.app, "ben")
      assert_raise Spending.Access.NotFound, fn -> live(ben, path <> "/delete") end
      erase(ctx, path)
      assert accounts(ctx.conn) == []
    end
  end
end
