defmodule Spending.ReconnectBanksTest do
  @moduledoc "Connecting again to banks that are broken, forget, or have Accounts alike."
  use SpendingWeb.ReconnectCase, async: true

  describe "connecting again" do
    test "after months finds the Account further back", ctx do
      history(ctx)
      connect(ctx)
      accounts = accounts(ctx.conn)
      before = transactions(ctx.conn)
      disconnect(ctx)
      TestClock.advance(ctx.app.clock, day: 80)
      buy(ctx, "Bakery", amount: "-7")
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, [{"Bakery", "7.00"} | before])
    end

    test "while the bank needs a new sign-in finds the Account once that is done", ctx do
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      ctx = renew(ctx)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
      connect(ctx)
      assert length(accounts(ctx.conn, "/review")) == 1
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
      sync_now(ctx)
      assert_same(ctx, accounts, before)
    end

    test "with the same id for the Account while the bank needs a new sign-in, too", ctx do
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      id = ctx.account
      StandInSimpleFIN.renew_ids(ctx.simplefin, id, id: id)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
      connect(ctx)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
      sync_now(ctx)
      assert_same(ctx, accounts, before)
    end

    test "to a bank that has forgotten some keeps those", ctx do
      lost = buy(ctx, "Kiosk", on: ago(ctx, 5))
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      # The same request holds some that the bank still has, and some it hasn't.
      StandInSimpleFIN.remove_transaction(ctx.simplefin, ctx.account, lost)
      StandInSimpleFIN.update_bank(ctx.simplefin, ctx.bank, keeps_days: 30)
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, before)
    end

    test "tells two alike apart by their Transactions", ctx do
      other = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Checking")
      history(ctx)

      for {name, days} <- [{"Florist", 4}, {"Dentist", 20}],
          do: buy(%{ctx | account: other}, name, on: ago(ctx, days))

      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      pages = for {_, path} <- accounts, do: shown(ctx.conn, path) =~ "Florist"
      disconnect(ctx)
      StandInSimpleFIN.renew_ids(ctx.simplefin, other)
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, before)
      assert pages == for({_, path} <- accounts, do: shown(ctx.conn, path) =~ "Florist")
    end
  end

  test "days that no bank has any more are said to be missing", ctx do
    StandInSimpleFIN.update_bank(ctx.simplefin, ctx.bank, keeps_days: 90)
    history(ctx)
    connect(ctx)
    [{_, path}] = accounts(ctx.conn)
    disconnect(ctx)
    TestClock.advance(ctx.app.clock, day: 200)
    buy(ctx, "Bakery", amount: "-7", on: ago(ctx, 10))
    connect(ctx)
    assert shown(ctx.conn, path) =~ "may lack Transactions from"
    assert length(accounts(ctx.conn)) == 1
  end
end
