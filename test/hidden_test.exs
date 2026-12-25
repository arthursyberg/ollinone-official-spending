defmodule Spending.HiddenTest do
  @moduledoc "Hiding a purchase from those the Account is shared with, and showing it again."
  use SpendingWeb.HiddenCase, async: true

  @words ["Ring Shop", "ZQX", "90.00", "surprise"]

  test "leaves no trace but the bank's balance, and pages that had it lose it", ctx do
    before = everything(ctx.ben)
    ring(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")

    view = open(ctx.conn, path)
    work = %{category_id: option(view, "Gifts"), tags_text: "surprise", note: "a surprise"}
    view |> form("#edit", edit: work) |> render_submit()
    assert shown(ctx.ben, path) =~ "surprise"

    open = watch(ctx.ben)
    hide(ctx, path)
    assert_told(open, ["Ring Shop"])
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, [id(path) | @words])
    assert_raise Spending.Access.NotFound, fn -> live(ctx.ben, path) end

    # Its User still has it, with all that is known about it.
    assert hidden(ctx.conn) == ["ZQX Ring Shop"]
    assert shown(ctx.conn, path) =~ "Only you see this."
    assert "ZQX Ring Shop" in names(ctx.conn)

    sync_now(ctx)
    assert_no_trace(ctx.ben, [id(path) | @words])

    hide(ctx, path, false)
    assert shown(ctx.ben, path) =~ "surprise"
    assert hidden(ctx.conn) == []
  end

  test "can't be reached through what a page sends", ctx do
    ring(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")
    hide(ctx, path)

    for what <- [%{name: "x"}, %{add_tags: "x"}], sent <- [id(path), Ecto.UUID.generate()] do
      Process.flag(:trap_exit, true)
      view = open(ctx.ben, "/transactions")
      list = view |> element("#bulk") |> render_change(%{ids: [sent]})
      refute list =~ "Ring Shop"

      assert {{%Spending.Access.NotFound{}, _}, _} =
               catch_exit(view |> element("#bulk") |> render_submit(%{bulk: what}))
    end
  end

  test "undoing hides and shows it like saying so", ctx do
    ring(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")
    undo = fn -> ctx.conn |> open("/transactions") |> element("#undo") |> render_click() end

    hide(ctx, path)
    undo.()
    assert shown(ctx.ben, path) =~ "Ring Shop"

    hide(ctx, path)
    hide(ctx, path, false)
    open = watch(ctx.ben)
    undo.()
    assert_told(open, ["Ring Shop"])
    assert_no_trace(ctx.ben, [id(path) | @words])

    # Undoing something else about it leaves it Hidden.
    ctx.conn |> open(path) |> form("#edit", edit: %{note: "Blue box"}) |> render_submit()
    undo.()
    assert_no_trace(ctx.ben, [id(path) | @words])
  end

  test "typed by hand, it is never there for anyone else", ctx do
    cash = add_account(ctx.conn, name: "Cash", starting_balance: "200")
    share(ctx.conn, cash, "ben")
    fields = [description: "Zorblax", amount: "90", edit: %{hidden: "true"}]
    open = watch(ctx.ben)
    path = add_transaction(ctx.conn, cash, fields)
    assert_untold(open)
    assert_no_trace(ctx.ben, ["Zorblax", "90.00", id(path)])
    # What is really in it
    assert shown(ctx.ben, cash) =~ "$110.00"
    # One hidden before sharing isn't there either.
    cem = sign_in(ctx.app, "cem")
    share(ctx.conn, cash, "cem")
    assert_no_trace(cem, ["Zorblax", "90.00", id(path)])
  end
end
