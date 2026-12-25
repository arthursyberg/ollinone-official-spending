defmodule Spending.ClosedAccountTest do
  @moduledoc "An Account that SimpleFIN no longer lists, because its User closed it at the bank."
  use SpendingWeb.ReconnectCase, async: true
  import SpendingWeb.AlertCase

  # Savings goes on, and Checking is no longer listed.
  setup ctx do
    savings = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Savings", balance: "7")
    buy(ctx, "Bakery", amount: "-30")
    connect(ctx)
    paths = Map.new(accounts(ctx.conn))
    StandInSimpleFIN.list_account(ctx.simplefin, ctx.account, false)
    sync_after(ctx, hour: 6)
    %{savings: savings, path: paths["Checking"]}
  end

  @said "The last answer had nothing about Checking."

  defp say(ctx, button),
    do: ctx.conn |> open(ctx.path) |> element("button", button) |> render_click()

  test "its User says so, and is told of it no more, and keeps its history", ctx do
    assert alerts(ctx.conn, "connection") == [@said]
    assert has_element?(open(ctx.conn, "/connections"), ".problems a[href='#{ctx.path}']")
    say(ctx, "It is closed")

    for _ <- 1..3 do
      # Nor that it is empty now
      assert for({_, text} <- alerts(ctx.conn), text =~ "Checking", do: text) == []
      refute shown(ctx.conn, "/connections") =~ "nothing about"
      page = shown(ctx.conn, ctx.path)
      assert page =~ "You said that this Account is closed"
      refute page =~ "nothing about"
      assert page =~ "Bakery"
      sync_after(ctx, day: 40)
    end

    # The rest isn't held up by it: one request each time.
    before = asked(ctx)
    sync_now(ctx)
    assert asked(ctx) == before + 1
    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  test "they can take it back", ctx do
    say(ctx, "It is closed")
    say(ctx, "It isn't closed")
    assert alerts(ctx.conn, "connection") == [@said]
    sync_after(ctx, hour: 6)
    assert alerts(ctx.conn, "connection") == [@said]
  end

  test "it goes on by itself if SimpleFIN lists it again", ctx do
    say(ctx, "It is closed")
    buy(ctx, "Kiosk")
    sync_after(ctx, day: 60)
    StandInSimpleFIN.list_account(ctx.simplefin, ctx.account, true)
    sync_now(ctx)
    page = shown(ctx.conn, ctx.path)
    refute page =~ "is closed"
    refute page =~ "may lack"
    for name <- ["Bakery", "Kiosk"], do: assert(count(page, name <> " ") == 1)
    assert length(accounts(ctx.conn)) == 2

    # And a problem is one again.
    StandInSimpleFIN.list_account(ctx.simplefin, ctx.account, false)
    sync_after(ctx, hour: 6)
    assert alerts(ctx.conn, "connection") == [@said]
  end

  test "also from another Connection", ctx do
    say(ctx, "It is closed")
    buy(ctx, "Kiosk")
    StandInSimpleFIN.list_account(ctx.simplefin, ctx.account, true)
    connect(ctx)
    assert length(accounts(ctx.conn)) == 2
    page = shown(ctx.conn, ctx.path)
    refute page =~ "is closed"
    assert page =~ "Kiosk"
  end

  test "whoever it is shared with isn't told, and can't say so", ctx do
    ben = sign_in(ctx.app, "ben")
    share(ctx.conn, ctx.path, "ben")
    before = shown(ben, ctx.path)
    say(ctx, "It is closed")
    assert shown(ben, ctx.path) == before
    view = open(ben, ctx.path)
    refute has_element?(view, "button", "closed")
    Process.flag(:trap_exit, true)
    assert catch_exit(render_click(view, "closed", %{"closed" => "false"}))
  end
end
