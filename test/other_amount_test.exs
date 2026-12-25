defmodule Spending.OtherAmountTest do
  @moduledoc """
  A Pending purchase that its User worked on, and one at the same shop that settled for a very
  different amount: a hotel's or a petrol station's hold. Only the User can say.
  """
  use SpendingWeb.PendingCase, async: true
  import SpendingWeb.ReceiptCase, only: [attach: 3, contents: 2, png: 0]

  for {how, held, settled} <- [{"less", "-150", "-62"}, {"much more", "-1", "-58"}] do
    describe "one that settled for #{how}" do
      setup ctx do
        id = hold(ctx, "Grand Hotel", unquote(held))
        connect(ctx)
        work_on(ctx, page(ctx.conn, "Grand Hotel"))
        days(ctx, 2)
        settle_as(ctx, id, amount: unquote(settled))
        %{settled: "-$" <> String.trim(unquote(settled), "-") <> ".00"}
      end

      test "is asked about, and keeps the work if it is the same", ctx do
        unsure(ctx, [1])
        assert length(rows(ctx.conn)) == 2
        assert length(rows(ctx.conn, "/review")) == 2
        say(ctx, :same)
        sync(ctx)
        refute assert_work(ctx, ctx.settled).pending
        assert length(rows(ctx.conn)) == 1
      end

      test "or lets the hold go with the next sync if it is another", ctx do
        unsure(ctx, [1])
        say(ctx, :separate)
        assert questions(ctx.conn) == []
        ctx.conn |> open("/transactions") |> element("#undo") |> render_click()
        unsure(ctx, [1])
        say(ctx, :separate)
        sync(ctx)
        assert amounts(ctx.conn) == [ctx.settled]
        # Nor is it asked again for the next one there.
        buy(ctx, "Grand Hotel", amount: "-7")
        sync(ctx)
        assert length(rows(ctx.conn)) == 2
      end
    end
  end

  test "it is asked too if the hold was gone for a while", ctx do
    id = hold(ctx, "Grand Hotel", "-150")
    connect(ctx)
    attach(ctx.conn, page(ctx.conn, "Grand Hotel"), png())
    remove(ctx, id)
    sync(ctx)
    assert rows(ctx.conn) == []
    days(ctx, 1)
    buy(ctx, "Grand Hotel", amount: "-62")
    unsure(ctx, [1])
    say(ctx, :same)
    sync(ctx)
    assert [%{amount: "-$62.00", path: path}] = rows(ctx.conn)
    assert contents(ctx.conn, path) == [png()]
  end

  test "it isn't once the bank sends one that fits", ctx do
    hold = hold(ctx, "Grand Hotel", "-150")
    connect(ctx)
    work_on(ctx, page(ctx.conn, "Grand Hotel"))
    remove(ctx, hold)
    buy(ctx, "Grand Hotel", amount: "-9")
    unsure(ctx, [1])
    buy(ctx, "Grand Hotel", amount: "-150")
    sync(ctx)
    refute assert_work(ctx, "-$150.00").pending
    assert Enum.sort(amounts(ctx.conn)) == ["-$150.00", "-$9.00"]
  end
end
