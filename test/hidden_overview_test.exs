defmodule Spending.HiddenOverviewTest do
  @moduledoc "The Overview of who counts a Shared Account as their own, without what is Hidden in it."
  use SpendingWeb.HiddenCase, async: true
  import SpendingWeb.OverviewCase, only: [middle: 1, sum: 1, bubbles: 1, day: 2]

  defp seen(conn) do
    view = open(conn, "/")

    {middle(view), sum(view), bubbles(view), day(view, "2026-06-14"),
     text(query(view, "#latest"))}
  end

  test "what is Hidden is in none of its figures but its User's", ctx do
    before = everything(ctx.ben)
    others = seen(ctx.ben)
    own = seen(ctx.conn)

    ring(ctx, on: ~D[2026-06-14])
    path = page(ctx.conn, "ZQX Ring Shop")
    # Until it is Hidden, it is in them.
    refute seen(ctx.ben) == others
    open = open(ctx.ben, "/")
    hide(ctx, path)

    refute seen(ctx.conn) == own
    assert seen(ctx.ben) == others
    # A page that was open loses it too.
    until(fn -> ctx.ben |> open("/") |> query("#latest") |> text() == elem(others, 4) end)
    refute Process.alive?(open.pid) and render(open) =~ "ZQX"
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, ["ZQX", "90.00", id(path)])
  end
end
