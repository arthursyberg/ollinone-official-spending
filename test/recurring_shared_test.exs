defmodule Spending.RecurringSharedTest do
  @moduledoc "Bills in an Account that is shared, for those who can only look."
  use SpendingWeb.RecurringCase, async: true

  setup do
    app = start_spending()
    conn = sign_in(app, "ana")
    ben = sign_in(app, "ben")
    ctx = %{app: app, conn: conn, ben: ben, account: add_account(conn, name: "House")}
    repeat(ctx, "Gym", ["30"], ~w(2026-04-10 2026-05-10 2026-06-10))
    repeat(ctx, "Water", ["50"], ~w(2026-04-12 2026-05-12 2026-06-12))
    assert bills(ben) == []
    share(conn, ctx.account, "ben")
    ctx
  end

  test "they see its bills as its owner corrected them, but can change none", ctx do
    assert ["Gym", "Water"] = ctx.ben |> names() |> Enum.sort()
    assert bill(ctx.ben, "Gym").text =~ "House (ana's)"
    path = bill(ctx.ben, "Gym").path

    {:ok, view, _} = live(ctx.conn, path)

    view
    |> form("#recurring", recurring: %{name: "Climbing", amount_text: "33"})
    |> render_submit()

    {:ok, view, _} = live(ctx.conn, bill(ctx.conn, "Water").path)
    view |> element("button", "Not recurring") |> render_click()

    assert [%{name: "Climbing", amount: "−$33.00"}] = bills(ctx.ben)
    refute shown(ctx.ben, "/recurring") =~ "Water"

    {:ok, view, html} = live(ctx.ben, path)
    refute html =~ "Correct it"
    Process.flag(:trap_exit, true)
    assert {{%Spending.Access.Forbidden{}, _}, _} = catch_exit(render_click(view, "dismiss"))
    assert [%{name: "Climbing"}] = bills(ctx.ben)
  end

  test "they count only once the Account does", ctx do
    refute shown(ctx.ben, "/recurring") =~ "$960.00 a year"
    assert expected(ctx.ben) == ""
    {:ok, view, _} = live(ctx.ben, ctx.account)
    view |> element("button", "Count it in my totals") |> render_click()
    assert shown(ctx.ben, "/recurring") =~ "$960.00 a year"

    stop_sharing(ctx.conn, ctx.account)
    assert bills(ctx.ben) == []
  end
end
