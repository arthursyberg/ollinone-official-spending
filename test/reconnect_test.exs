defmodule Spending.ReconnectTest do
  @moduledoc "Connecting SimpleFIN again carries on in the same Accounts."
  use SpendingWeb.ReconnectCase, async: true

  describe "connecting again" do
    for {how, renewed} <- [
          {"with the same ids", [ids: :none]},
          {"with a new id for the Account", [ids: :account]},
          {"with new ids for everything", []}
        ] do
      test "#{how} carries on in the same Account, with what was changed", ctx do
        history(ctx)
        connect(ctx)
        accounts = accounts(ctx.conn)
        path = transaction(ctx.conn, "Bookshop")
        ctx.conn |> once(path) |> form("#edit", edit: %{note: "For Ben"}) |> render_submit()
        before = transactions(ctx.conn)
        disconnect(ctx)
        TestClock.advance(ctx.app.clock, day: 2)
        buy(ctx, "Bakery", amount: "-7")
        ctx = renew(ctx, unquote(renewed))
        connect(ctx)

        assert_same(ctx, accounts, [{"Bakery", "7.00"} | before])
        assert ctx.conn |> once(path) |> render() =~ "For Ben"
      end
    end

    test "a purchase that was Pending settles", ctx do
      history(ctx)
      id = buy(ctx, "Bistro", amount: "-20", pending: true)
      connect(ctx)
      accounts = accounts(ctx.conn)
      before = transactions(ctx.conn)
      disconnect(ctx)
      TestClock.advance(ctx.app.clock, day: 1)
      StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, id, amount: "-24")
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, [{"Bistro", "24.00"} | before -- [{"Bistro", "20.00"}]])
    end

    test "a purchase that is still Pending is there once", ctx do
      history(ctx)
      buy(ctx, "Bistro", amount: "-20", pending: true)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, before)
    end
  end
end
