defmodule Spending.DisconnectTest do
  @moduledoc "Disconnecting SimpleFIN, and two SimpleFIN Connections at once."
  use SpendingWeb.ReconnectCase, async: true

  describe "disconnecting" do
    test "asks first, then keeps the history and never asks SimpleFIN again", ctx do
      history(ctx)
      connect(ctx)
      before = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      requests = asked(ctx)
      TestClock.advance(ctx.app.clock, day: 1)

      assert {accounts(ctx.conn), transactions(ctx.conn)} == before
      refute shown(ctx.conn, "/connections") =~ "Sync now"
      [{_, path}] = accounts(ctx.conn)
      assert shown(ctx.conn, path) =~ "SimpleFIN is disconnected, so this no longer updates."
      Process.sleep(100)
      assert asked(ctx) == requests
    end

    test "in the middle of a sync ends that", ctx do
      history(ctx)
      StandInSimpleFIN.hold(ctx.simplefin)
      view = open(ctx.conn, "/connections")
      token = StandInSimpleFIN.setup_token(ctx.simplefin)
      view |> form("#connect", connection: %{token: token}) |> render_submit()
      until(fn -> asked(ctx) == 1 end)
      disconnect(ctx)
      StandInSimpleFIN.release(ctx.simplefin)
      connect(ctx)
      assert length(accounts(ctx.conn)) == 1
      assert length(transactions(ctx.conn)) == 5
    end

    test "is for its own User only", ctx do
      connect(ctx)
      path = ctx.conn |> once("/connections") |> render() |> query("a.delete") |> href_of()
      ben = sign_in(ctx.app, "ben")
      assert_raise Spending.Access.NotFound, fn -> live(ben, path) end
    end

    test "says of an old token that it was used", ctx do
      token = StandInSimpleFIN.setup_token(ctx.simplefin)
      connect_simplefin(ctx.conn, token)
      disconnect(ctx)
      view = open(ctx.conn, "/connections")
      view |> form("#connect", connection: %{token: token}) |> render_submit()
      until(fn -> render(view) =~ "You have already connected with this token" end)
    end
  end

  describe "connecting again" do
    test "before disconnecting, the newer one feeds the Account, and then the older again", ctx do
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      TestClock.advance(ctx.app.clock, minute: 1)
      connect(ctx)
      assert {accounts(ctx.conn), transactions(ctx.conn)} == {accounts, before}
      sync_after(ctx, hour: 6)
      sync_after(ctx, hour: 6)
      assert {accounts(ctx.conn), transactions(ctx.conn)} == {accounts, before}

      # The newer one is listed last.
      path =
        ctx.conn
        |> once("/connections")
        |> render()
        |> query("a.delete")
        |> LazyHTML.attribute("href")
        |> List.last()

      ctx.conn |> once(path) |> element("button", "Disconnect") |> render_click()
      buy(ctx, "Bakery", amount: "-7")
      sync_after(ctx, hour: 6)
      assert_same(ctx, accounts, [{"Bakery", "7.00"} | before])
    end
  end
end
