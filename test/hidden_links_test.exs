defmodule Spending.HiddenLinksTest do
  @moduledoc "What would give a Hidden purchase away: a refund, a Transfer and what is learned."
  use SpendingWeb.HiddenCase, async: true

  test "a refund of it is Hidden too, from the start and also when it is unsure", ctx do
    for _ <- 1..3, do: ring(ctx)
    [_, _, _] = purchases = for %{name: "ZQX Ring Shop", path: path} <- rows(ctx.conn), do: path
    for path <- purchases, do: hide(ctx, path)
    sync_after(ctx, day: 1)
    before = everything(ctx.ben)
    open = watch(ctx.ben)

    buy(ctx, "ZQX RING SHOP 0042", amount: "90")
    buy(ctx, "ZQX RING SHOP 0042", amount: "35")
    sync_now(ctx)
    assert_same(before, everything(ctx.ben))
    assert_untold(open)
    assert length(hidden(ctx.conn)) == 5

    unsure = Enum.find(rows(ctx.conn), &(&1.amount == "+$35.00")).path
    assert shown(ctx.conn, unsure) =~ "it may belong to one that you hid"

    # Until its User says that it pays back something else.
    view = open(ctx.conn, unsure)
    view |> form("#refund", refund: %{search: "corner"}) |> render_change()
    view |> element("#purchases li:first-child button") |> render_click()
    assert shown(ctx.ben, "/transactions") =~ "35.00"
    assert length(hidden(ctx.conn)) == 4
  end

  test "the other side of a Transfer is Hidden too, and what may be one", ctx do
    buy(ctx, "Moved to pot", amount: "-90")
    sync_now(ctx)
    path = page(ctx.conn, "Moved to pot")
    hide(ctx, path)
    sync_after(ctx, day: 1)
    before = everything(ctx.ben)

    buy(%{ctx | account: ctx.savings}, "Pot from card", amount: "90")
    sync_now(ctx)
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, ["Pot from card", "Moved to pot", "90.00", id(path)])
    other = page(ctx.conn, "Pot from card")
    assert shown(ctx.conn, other) =~ "Moved to pot"

    # Two that fit are no Transfer for sure, but either may be.
    buy(%{ctx | account: ctx.savings}, "Another", amount: "90")
    sync_now(ctx)
    refute shown(ctx.conn, other) =~ "This money moved"
    assert_same(before, everything(ctx.ben))

    # Its User can say which it is.
    link(ctx, path, "Pot from card")
    assert "Another" in names(ctx.ben)
    refute "Pot from card" in names(ctx.ben)
  end

  # The User says what the other side of the one at that path is.
  defp link(ctx, path, name) do
    view = open(ctx.conn, path)
    [row] = for li <- query(view, "#other-sides li"), text(li) =~ name, do: li
    [other] = row |> LazyHTML.query("button") |> LazyHTML.attribute("phx-value-other")
    view |> element("#other-sides button[phx-value-other='#{other}']") |> render_click()
  end

  test "nothing is learned from it", ctx do
    ring(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")
    view = open(ctx.conn, path)
    view |> form("#edit", edit: %{category_id: option(view, "Gifts")}) |> render_submit()
    # One that it was learned for before
    buy(ctx, "ZQX RING SHOP 0042", amount: "-8")
    sync_now(ctx)
    cheap = fn -> Enum.find(rows(ctx.conn), &(&1.amount == "-$8.00")) end
    assert cheap.().category == "Gifts"

    hide(ctx, path)
    refute cheap.().category == "Gifts"
    buy(ctx, "ZQX RING SHOP 0042", amount: "-7")
    sync_now(ctx)
    assert_no_trace(ctx.ben, ["90.00", id(path)])
    refute "Gifts" in for(row <- rows(ctx.ben), do: row.category)

    hide(ctx, path, false)
    assert cheap.().category == "Gifts"
  end
end
