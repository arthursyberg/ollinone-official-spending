defmodule Spending.PendingKeptTest do
  @moduledoc "When a Pending purchase goes away, and what is kept when it comes back."
  use SpendingWeb.PendingCase, async: true

  describe "a Pending purchase" do
    test "that the bank dropped goes away", ctx do
      buy(ctx, "Bakery")
      id = hold(ctx, "Grand Hotel", "-200")
      connect(ctx)
      remove(ctx, id)
      sync(ctx)
      assert amounts(ctx.conn) == ["-$1.00"]
    end

    test "goes away only after a complete, error-free answer", ctx do
      day_before = buy(ctx, "Bakery")
      id = hold(ctx, "Grand Hotel", "-200")
      connect(ctx)
      # Until the next one by itself is done, so that none comes between those below.
      sync_after(ctx, hour: 6)
      remove(ctx, id)

      for answer <- [
            {500, "oops"},
            &%{&1 | accounts: []},
            &%{&1 | errlist: [%{code: "gen.", msg: "Later"}]},
            &%{&1 | errlist: [%{code: "con.auth", msg: "Later", conn_id: ctx.bank}]}
          ] do
        StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, answer)
        sync_now(ctx)
        assert Enum.sort(amounts(ctx.conn)) == ["-$1.00", "-$200.00"]
      end

      # Nothing says so, but what is known to be there isn't.
      leaving_out(ctx, [day_before])
      sync_now(ctx)
      assert Enum.sort(amounts(ctx.conn)) == ["-$1.00", "-$200.00"]
      sync(ctx)
      assert amounts(ctx.conn) == ["-$1.00"]
    end

    test "that is gone for a while before it settles keeps the User's work", ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      remove(ctx, id)
      sync(ctx)
      assert rows(ctx.conn) == []
      days(ctx, 1)
      buy(ctx, "Corner Bistro", amount: "-23")
      sync(ctx)
      assert_work(ctx, "-$23.00")
    end

    test "that comes back, or gets another id while Pending, keeps it too", ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      leaving_out(ctx, [id])
      sync_now(ctx)
      assert rows(ctx.conn) == []
      sync(ctx)
      assert_work(ctx, "-$20.00")
      StandInSimpleFIN.change_transaction(ctx.simplefin, ctx.account, id, id: "other")
      sync(ctx)
      assert assert_work(ctx, "-$20.00").pending
    end
  end
end
