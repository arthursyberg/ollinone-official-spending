defmodule Spending.HiddenDuplicatesTest do
  @moduledoc "A Hidden purchase stays Hidden while its User hasn't said which one it became."
  use SpendingWeb.PendingCase, async: true
  import SpendingWeb.Traces

  setup ctx do
    TestClock.set(ctx.app.clock, ~U[2026-06-15 12:00:00.000000Z])
    StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, balance: "500")
    buy(ctx, "Corner Market", amount: "-30", on: ~D[2026-06-10])
    ring = hold(ctx, "ZQX RING SHOP", "-90")
    connect(ctx)
    ben = sign_in(ctx.app, "ben")
    [joint] = ctx.conn |> once("/") |> query("#accounts a") |> LazyHTML.attribute("href")
    share(ctx.conn, joint, "ben")
    path = page(ctx.conn, "ZQX Ring Shop")
    hide(ctx, path)
    later(Map.merge(ctx, %{ben: ben, ring: ring, path: path}), 1)
  end

  # `before` is what Ben sees that day.
  defp later(ctx, n) do
    sync_after(ctx, day: n)
    Map.put(ctx, :before, everything(ctx.ben))
  end

  defp hide(ctx, path) do
    ctx.conn |> once(path) |> form("#edit", edit: %{hidden: "true"}) |> render_submit()
  end

  defp assert_still_hidden(ctx) do
    now = everything(ctx.ben)
    assert_same(ctx.before, now)
    assert_no_trace(ctx.ben, ["Ring Shop", "ZQX", "90.00", Path.basename(ctx.path)])
  end

  describe "that may have become either of two" do
    setup ctx do
      remove(ctx, ctx.ring)
      for amount <- ["-90", "-99"], do: buy(ctx, "ZQX RING SHOP", amount: amount)
      unsure(ctx, [2])
      :ok
    end

    test "hides both, whatever its User answers", ctx do
      assert_still_hidden(ctx)
      say(ctx, :same)
      assert_still_hidden(ctx)
      assert ctx.conn |> once("/transactions") |> render() |> count("hidden-mark") == 2
      ctx.conn |> once("/transactions") |> element("#undo") |> render_click()
      assert_still_hidden(ctx)
      say(ctx, :separate)
      assert_still_hidden(ctx)
      sync_now(ctx)
      assert_still_hidden(ctx)
    end
  end

  test "two alike, of which one is Hidden, may be either", ctx do
    twin = hold(ctx, "ZQX RING SHOP", "-90")
    sync_now(ctx)
    assert "ZQX Ring Shop" in for(row <- rows(ctx.ben), do: row.name)
    for id <- [ctx.ring, twin], do: settle_as(ctx, id)
    open = watch(ctx.ben)
    TestClock.advance(ctx.app.clock, minute: 1)
    sync_now(ctx)
    assert_told(open, ["Ring Shop"])
    assert_no_trace(ctx.ben, ["Ring Shop", "ZQX", "90.00", Path.basename(ctx.path)])
  end

  test "hiding one of a possible duplicate hides what it may be", ctx do
    ctx.conn |> once(ctx.path) |> form("#edit", edit: %{hidden: "false"}) |> render_submit()
    remove(ctx, ctx.ring)
    for amount <- ["-90", "-99"], do: buy(ctx, "ZQX RING SHOP", amount: amount)
    unsure(ctx, [2])
    assert ctx.ben |> rows() |> length() == 4
    hide(ctx, ctx.path)
    assert_still_hidden(ctx)
    sync_now(ctx)
    assert_still_hidden(ctx)
  end
end
