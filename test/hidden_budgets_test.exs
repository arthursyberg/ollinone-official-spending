defmodule Spending.HiddenBudgetsTest do
  @moduledoc "A Hidden purchase counts in no Budget that somebody else sees, wherever it is."
  use SpendingWeb.HiddenCase, async: true
  import SpendingWeb.BudgetCase, except: [start: 1]

  @limits %{"Gifts" => "500", "Other" => "400", "Shopping" => "300"}

  # Ana's covers the Shared Accounts and one of her own, and is shared with Ben. His covers
  # the Shared ones.
  setup ctx do
    pot = add_account(ctx.conn, name: "Pot")
    add_transaction(ctx.conn, pot, amount: "6", category: "Gifts", date: "2026-06-12")
    shared = Map.values(ctx.paths)
    path = add_budget(ctx.conn, [pot | shared], @limits, rolls: "true")
    share_budget(ctx.conn, path, "ben")
    add_budget(ctx.ben, shared, @limits, name: "Bens plan", rolls: "true")
    Map.merge(ctx, %{pot: pot, budget: path})
  end

  defp gift(ctx, path) do
    view = open(ctx.conn, path)

    view
    |> form("#edit", edit: %{category_id: option(view, "Gifts"), hidden: "true"})
    |> render_submit()
  end

  test "not one in a Shared Account, now or once it rolled over or is suggested", ctx do
    before = everything(ctx.ben)
    ring(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")
    gift(ctx, path)
    assert limits(ctx.conn)["Gifts"] =~ "$96.00 of $500.00 spent"
    assert limits(ctx.ben)["Gifts"] =~ "$6.00 of $500.00 spent"
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, ["ZQX", "90.00", "96.00", "404.00", id(path)])

    sync_after(ctx, day: 20)
    assert limits(ctx.conn)["Gifts"] =~ "$904.00 left"
    assert limits(ctx.ben)["Gifts"] =~ "$994.00 left"
    assert limits(ctx.ben, "Bens plan")["Gifts"] =~ "$1,000.00 left"
    assert_no_trace(ctx.ben, ["ZQX", "90.00", "904.00", id(path)])

    # A limit is there for all to see, so Ana's suggestions don't have it either.
    page = shown(ctx.conn, "/budgets/new")
    assert page =~ "about $6.00 a month"
    refute page =~ "about $96.00 a month"
  end

  test "not one in a Private Account either, nor what would give it away", ctx do
    before = everything(ctx.ben)
    open = watch(ctx.ben)
    fields = [description: "Jeweller", date: "2026-06-13"]
    view = open(ctx.conn, ctx.pot <> "/transactions/new")
    edit = %{category_id: option(view, "Gifts"), hidden: "true"}

    fields = %{
      description: fields[:description],
      amount_text: "90",
      date: fields[:date],
      edit: edit
    }

    view |> form("#transaction", transaction: fields) |> render_submit()
    # Which pays some of it back
    add_transaction(ctx.conn, ctx.pot,
      description: "Jeweller",
      amount: "35",
      direction: "credit",
      date: "2026-06-14"
    )

    assert limits(ctx.conn)["Gifts"] =~ "$61.00 of $500.00 spent"
    assert_same(before, everything(ctx.ben))
    assert_untold(open)
    assert_no_trace(ctx.ben, ["Jeweller", "Pot", "90.00", "55.00", "61.00"])
  end

  test "whoever has the Budget open loses what is Hidden from then on", ctx do
    path = add_transaction(ctx.conn, ctx.pot, amount: "90", category: "Gifts", date: "2026-06-13")
    open = watch(ctx.ben)
    assert limits(ctx.ben)["Gifts"] =~ "$96.00 of"
    view = open(ctx.conn, path)
    view |> form("#transaction", transaction: %{edit: %{hidden: "true"}}) |> render_submit()
    assert_told(open, ["$96.00 of"])
    assert limits(ctx.ben)["Gifts"] =~ "$6.00 of"
  end
end
