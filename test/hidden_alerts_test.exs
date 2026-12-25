defmodule Spending.HiddenAlertsTest do
  @moduledoc "Nothing that is Hidden, or Private to somebody else, causes an Alert."
  use SpendingWeb.HiddenCase, async: true
  import SpendingWeb.AlertCase
  import SpendingWeb.BudgetCase, only: [add_budget: 3, add_budget: 4, limits: 1, share_budget: 3]

  test "a large purchase tells only who sees it, and no longer once it is Hidden", ctx do
    buy(ctx, "ZQX RING SHOP 0042", amount: "-900")
    sync_now(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")
    assert [_] = alerts(ctx.conn, "large")
    assert ["$900.00 went out of Checking (ana's)" <> _] = alerts(ctx.ben, "large")
    open = watch(ctx.ben)

    hide(ctx, path)
    assert_told(open, ["900.00"])
    assert [_] = alerts(ctx.conn, "large")
    assert alerts(ctx.ben) == []
    assert_no_trace(ctx.ben, ["ZQX", "900.00", id(path)])
  end

  test "one that comes Hidden is told to nobody else, nor by an open page", ctx do
    buy(ctx, "ZQX RING SHOP 0042", amount: "-900")
    sync_now(ctx)
    hide(ctx, page(ctx.conn, "ZQX Ring Shop"))
    before = everything(ctx.ben)
    open = watch(ctx.ben)

    # What may be the same purchase is Hidden from the start.
    pot = add_account(ctx.conn, name: "Pot")
    view = open(ctx.conn, pot <> "/transactions/new")
    fields = %{description: "Jeweller", amount_text: "950", edit: %{hidden: "true"}}
    view |> form("#transaction", transaction: fields) |> render_submit()

    assert length(alerts(ctx.conn, "large")) == 2
    sync_after(ctx, hour: 6)
    assert_same(before, everything(ctx.ben))
    assert_untold(open)
  end

  test "a Budget is nearly spent for each by what they see", ctx do
    shared = Map.values(ctx.paths)
    path = add_budget(ctx.conn, shared, %{"Gifts" => "100", "Shopping" => "500"})
    share_budget(ctx.conn, path, "ben")
    add_budget(ctx.ben, shared, %{"Gifts" => "100"}, name: "Bens plan")
    before = everything(ctx.ben)

    ring(ctx, amount: "-95")
    ring = page(ctx.conn, "ZQX Ring Shop")
    view = open(ctx.conn, ring)
    edit = %{category_id: option(view, "Gifts"), hidden: "true"}
    view |> form("#edit", edit: edit) |> render_submit()

    assert alerts(ctx.conn, "budget") == ["Home: Gifts has $5.00 left of $100.00."]
    assert alerts(ctx.ben) == []
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, ["ZQX", "95.00", id(ring)])

    hide(ctx, ring, false)

    assert Enum.sort(alerts(ctx.ben, "budget")) == [
             "Bens plan: Gifts has $5.00 left of $100.00.",
             "Home (ana's): Gifts has $5.00 left of $100.00."
           ]
  end

  test "a shared Budget over an Account they can't see tells them nothing", ctx do
    pot = add_account(ctx.conn, name: "Pot", starting_balance: "500")
    checking = ctx.paths["Checking"]
    path = add_budget(ctx.conn, [pot, checking], %{"Gifts" => "100"})
    share_budget(ctx.conn, path, "ben")

    fields = [description: "Jeweller", amount: "95", category: "Gifts", date: "2026-06-13"]
    add_transaction(ctx.conn, pot, fields)
    assert ["Home: Gifts has $5.00 left of $100.00."] = alerts(ctx.conn, "budget")
    assert limits(ctx.ben)["Gifts"] == "$5.00 left, $95.00 of $100.00 spent"
    assert alerts(ctx.ben) == []
    refute has_element?(open(ctx.ben, "/"), "#alerts-strip")

    # Once he sees every Account in it, it tells him too.
    share(ctx.conn, pot, "ben")
    assert ["Home (ana's): Gifts has $5.00 left of $100.00."] = alerts(ctx.ben, "budget")
    stop_sharing(ctx.conn, pot)
    assert alerts(ctx.ben) == []
  end

  test "bills are told by what each sees of them", ctx do
    # Long enough after the Account's first ones to be new
    sync_after(ctx, day: 14)

    for n <- 1..4 do
      if n > 1, do: sync_after(ctx, day: 7)
      buy(ctx, "ZQX RING SHOP 0042", amount: if(n == 4, do: "-99", else: "-90"))
      sync_now(ctx)
      hide(ctx, page(ctx.conn, "ZQX Ring Shop"))
    end

    assert ["ZQX Ring Shop went up from $90.00 to $99.00" <> _] = alerts(ctx.conn, "rise")
    assert ["ZQX Ring Shop is new" <> _] = alerts(ctx.conn, "new")
    assert alerts(ctx.ben) == []
    TestClock.advance(ctx.app.clock, day: 5)
    assert ["ZQX Ring Shop, $99.00, is due" <> _] = alerts(ctx.conn, "due")
    assert alerts(ctx.ben) == []
    assert_no_trace(ctx.ben, ["ZQX", "99.00"])
  end

  test "nobody else is told of a low balance or a broken connection", ctx do
    choose(ctx.conn, amounts: %{low: %{"USD" => "1000"}})
    choose(ctx.ben, amounts: %{low: %{"USD" => "1000"}})
    assert length(alerts(ctx.conn, "low")) == 2
    assert alerts(ctx.ben) == []

    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
    sync_after(ctx, hour: 6)
    assert [_] = alerts(ctx.conn, "connection")
    assert alerts(ctx.ben) == []
  end

  test "an Account that isn't counted, or no longer shared, tells nothing", ctx do
    buy(ctx, "Sofa", amount: "-900")
    sync_now(ctx)
    assert [_] = alerts(ctx.ben)
    view = open(ctx.ben, ctx.paths["Checking"])
    view |> element("button", "Leave it out of my totals") |> render_click()
    assert alerts(ctx.ben) == []
    view = open(ctx.ben, ctx.paths["Checking"])
    view |> element("button", "Count it in my totals") |> render_click()
    assert [_] = alerts(ctx.ben)
    stop_sharing(ctx.conn, ctx.paths["Checking"])
    assert alerts(ctx.ben) == []
  end
end
