defmodule Spending.BothRealTest do
  @moduledoc "Purchases that look alike and are both real."
  use SpendingWeb.PendingCase, async: true

  describe "purchases that are both real both count" do
    test "two alike, Pending or not, from the first to the last", ctx do
      ids = for _ <- 1..2, do: hold(ctx, "Coffee Cart", "-4")
      for _ <- 1..2, do: buy(ctx, "Bakery")
      connect(ctx)
      assert_total(ctx)
      sync(ctx)
      for id <- ids, do: settle_as(ctx, id)
      sync(ctx)
      assert Enum.sort(amounts(ctx.conn)) == ["-$1.00", "-$1.00", "-$4.00", "-$4.00"]
    end

    test "two alike of which one settles first", ctx do
      [first, second] = for _ <- 1..2, do: hold(ctx, "Coffee Cart", "-4")
      connect(ctx)
      settle_as(ctx, first)
      sync(ctx)
      assert ctx.conn |> rows() |> Enum.map(& &1.pending) |> Enum.sort() == [false, true]
      settle_as(ctx, second)
      sync(ctx)
      assert amounts(ctx.conn) == ["-$4.00", "-$4.00"]
    end

    test "two at one shop that settle together each keep their work", ctx do
      small = hold(ctx, "Coffee Cart", "-4")
      large = hold(ctx, "Coffee Cart", "-5")
      connect(ctx)
      work_on(ctx, Enum.find(rows(ctx.conn), &(&1.amount == "-$5.00")).path)
      settle_as(ctx, small)
      settle_as(ctx, large)
      sync(ctx)
      assert_work(ctx, "-$5.00")
      assert length(rows(ctx.conn)) == 2
    end

    test "a new one beside one that is still Pending", ctx do
      id = hold(ctx, "Coffee Cart", "-4")
      connect(ctx)
      buy(ctx, "Coffee Cart", amount: "-4")
      sync(ctx)
      assert length(rows(ctx.conn)) == 2
      settle_as(ctx, id)
      sync(ctx)
      assert length(rows(ctx.conn)) == 2
    end
  end
end
