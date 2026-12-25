defmodule Spending.HiddenPendingTest do
  @moduledoc "A Hidden Pending purchase stays Hidden whatever it becomes, sure or not."
  use SpendingWeb.PendingCase, async: true
  import SpendingWeb.Traces

  setup ctx do
    TestClock.set(ctx.app.clock, ~U[2026-06-15 12:00:00.000000Z])
    StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, balance: "500")
    buy(ctx, "Corner Market", amount: "-30", on: ~D[2026-06-10])
    ring = hold(ctx, "ZQX RING SHOP", "-90")
    connect(ctx)
    ben = sign_in(ctx.app, "ben")
    [joint] = ctx.conn |> open("/") |> query("#accounts a") |> LazyHTML.attribute("href")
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
    ctx.conn |> open(path) |> form("#edit", edit: %{hidden: "true"}) |> render_submit()
  end

  defp assert_still_hidden(ctx, open \\ nil) do
    now = everything(ctx.ben)
    assert_same(ctx.before, now)
    if open, do: assert_untold(open)
    assert_no_trace(ctx.ben, ["Ring Shop", "ZQX", "90.00", Path.basename(ctx.path)])
  end

  for {how, fields} <- [
        {"under a new id", []},
        {"with a tip", [amount: "-99.00"]},
        {"under another name", [description: "HOLDING CO 7781"]},
        {"for much more", [amount: "-400.00"]}
      ] do
    test "that settles #{how}", ctx do
      open = watch(ctx.ben)
      settle_as(ctx, ctx.ring, unquote(fields))
      sync_now(ctx)
      assert_still_hidden(ctx, open)
      sync_now(ctx)
      assert_still_hidden(ctx, open)
    end
  end

  test "that the bank drops days before it settles", ctx do
    remove(ctx, ctx.ring)
    sync_now(ctx)
    assert_still_hidden(ctx)
    ctx = later(ctx, 2)
    buy(ctx, "ZQX RING SHOP", amount: "-90")
    sync_now(ctx)
    assert_still_hidden(ctx)
  end

  test "that comes back Pending under other ids, one of which it is", ctx do
    remove(ctx, ctx.ring)
    for amount <- ["-90", "-95"], do: hold(ctx, "ZQX RING SHOP", amount)
    sync_now(ctx)
    assert_still_hidden(ctx)
  end

  test "that is missing from an answer with an error", ctx do
    leaving_out(ctx, [ctx.ring], "The bank was slow")
    buy(ctx, "ZQX RING SHOP", amount: "-90")
    sync_now(ctx)
    assert_still_hidden(ctx)
    remove(ctx, ctx.ring)
    sync_now(ctx)
    assert_still_hidden(ctx)
  end
end
