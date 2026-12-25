defmodule Spending.UserDeletionSyncTest do
  @moduledoc "A User deleted while a sync of theirs is under way."
  use SpendingWeb.FullLifeCase, async: true

  defp card(ctx), do: ctx.conn |> open("/") |> query("#accounts a") |> href()
  defp href(links), do: links |> LazyHTML.attribute("href") |> hd()

  defp start_sync(ctx) do
    asked = asked(ctx)
    StandInSimpleFIN.hold(ctx.simplefin)
    view = open(ctx.conn, "/connections")
    id = view |> query("[phx-click=sync]") |> LazyHTML.attribute("phx-value-id") |> hd()
    render_click(view, "sync", %{"id" => id})
    until(fn -> asked(ctx) > asked end)
  end

  # Nothing says when a sync has given up, but no job of it is left running then.
  defp let_it_end(ctx) do
    StandInSimpleFIN.release(ctx.simplefin)
    Process.sleep(300)
  end

  test "saves nothing more, and what others see stays as it was", ctx do
    buy(ctx, "Bakery", amount: "-7", on: ~D[2026-06-14])
    connect(ctx)
    card = card(ctx)
    share(ctx.conn, card, "ben")
    TestClock.advance(ctx.app.clock, minute: 5)
    buy(ctx, "Too late", amount: "-9")
    start_sync(ctx)
    erase(ctx)
    before = {shown(ctx.ben, card), left(ctx)}
    assert elem(before, 0) =~ "Bakery"
    assert elem(before, 0) =~ "at 12:00 PM"

    let_it_end(ctx)
    assert {shown(ctx.ben, card), left(ctx)} == before
    refute shown(ctx.ben, card) =~ "Too late"
    # A day later nothing asks for it either.
    asked = asked(ctx)
    TestClock.advance(ctx.app.clock, day: 1)
    Process.sleep(200)
    assert asked(ctx) == asked
  end

  test "leaves nothing, also of a first one", ctx do
    buy(ctx, "Bakery", amount: "-7")
    StandInSimpleFIN.hold(ctx.simplefin)
    view = open(ctx.conn, "/connections")
    token = StandInSimpleFIN.setup_token(ctx.simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> asked(ctx) > 0 end)
    erase(ctx)
    let_it_end(ctx)
    assert left(ctx) == %{}
  end
end
