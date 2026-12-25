defmodule Spending.ReconnectGapsTest do
  @moduledoc "Connecting again says what no bank has any more, and nothing else."
  use SpendingWeb.ReconnectCase, async: true

  describe "days that no bank has any more are said to be missing" do
    # Ana was away for that long, from a bank that keeps less, and bought something
    # meanwhile that it no longer has.
    defp away(ctx, keeps, days, meanwhile \\ fn -> :ok end) do
      StandInSimpleFIN.update_bank(ctx.simplefin, ctx.bank, keeps_days: keeps)
      history(ctx)
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      disconnect(ctx)
      TestClock.advance(ctx.app.clock, day: 5)
      buy(ctx, "Lost")
      TestClock.advance(ctx.app.clock, day: days - 5)
      buy(ctx, "Bakery", amount: "-7", on: ago(ctx, 10))
      meanwhile.()
      path
    end

    test "after many months", ctx do
      path = away(ctx, 90, 200)
      connect(ctx)
      assert shown(ctx.conn, path) =~ "may lack Transactions from"
      assert length(accounts(ctx.conn)) == 1
    end

    test "after two, from a bank that keeps one", ctx do
      path = away(ctx, 30, 60)
      connect(ctx)

      for _ <- 1..3 do
        page = shown(ctx.conn, path)
        assert page =~ "Checking may lack Transactions from Jun 15, 2026 to Aug 4, 2026"
        assert count(page, "may lack") == 1
        refute page =~ "Lost"
        sync_now(ctx)
      end

      assert length(accounts(ctx.conn)) == 1
    end

    test "and when the bank still had to be signed in to", ctx do
      path =
        away(ctx, 30, 60, fn -> StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank) end)

      connect(ctx)
      refute shown(ctx.conn, path) =~ "may lack"
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)

      for _ <- 1..2 do
        sync_now(ctx)
        page = shown(ctx.conn, path)
        assert page =~ "may lack Transactions from Jun 15, 2026 to Aug 4, 2026"
        assert count(page, "may lack") == 1
      end
    end

    test "and when only its User knows that it is the same Account", ctx do
      path = away(ctx, 30, 60)
      ctx = renew(ctx)
      connect(ctx)
      [{_, new}] = accounts(ctx.conn, "/review")
      ctx.conn |> open(new) |> element("button", "It's the same") |> render_click()

      for _ <- 1..2 do
        page = shown(ctx.conn, path)
        assert page =~ "may lack Transactions from Jun 15, 2026 to Aug 4, 2026"
        assert count(page, "may lack") == 1
        sync_now(ctx)
      end
    end
  end

  describe "nothing is said to be missing" do
    for {how, renewed} <- [{"the same ids", [ids: :none]}, {"new ids", []}] do
      test "when all came, with #{how}", ctx do
        history(ctx)
        connect(ctx)
        [{_, path}] = accounts(ctx.conn)
        disconnect(ctx)
        TestClock.advance(ctx.app.clock, day: 80)
        ctx = renew(ctx, unquote(renewed))
        connect(ctx)
        refute shown(ctx.conn, path) =~ "may lack"
        sync_now(ctx)
        refute shown(ctx.conn, path) =~ "may lack"
      end
    end

    test "of an Account in which nothing happened", ctx do
      StandInSimpleFIN.update_bank(ctx.simplefin, ctx.bank, keeps_days: 30)
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      disconnect(ctx)
      TestClock.advance(ctx.app.clock, day: 60)
      connect(ctx)
      refute shown(ctx.conn, path) =~ "may lack"
    end

    test "when its User says only months later that it is the same Account", ctx do
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      disconnect(ctx)
      ctx = renew(ctx)
      connect(ctx)
      [{_, new}] = accounts(ctx.conn, "/review")
      for _ <- 1..4, do: sync_after(ctx, day: 30)
      ctx.conn |> open(new) |> element("button", "It's the same") |> render_click()
      refute shown(ctx.conn, path) =~ "may lack"
    end
  end
end
