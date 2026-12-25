defmodule Spending.HiddenForecastTest do
  @moduledoc "The forecast of a Shared Account for who can only look, without what is Hidden in it."
  use SpendingWeb.HiddenCase, async: true
  import SpendingWeb.AlertCase

  defp ending(conn, name) do
    row = conn |> once("/forecast") |> query("#forecasts li") |> Enum.find(&(text(&1) =~ name))
    row && row |> LazyHTML.query(".cost .amount") |> text()
  end

  test "what is Hidden is typical for its User alone", ctx do
    # Until there are 30 days of Transactions, nothing is typical.
    sync_after(ctx, day: 30)
    before = everything(ctx.ben)
    seen = ending(ctx.ben, "Checking")
    assert ending(ctx.conn, "Checking") == seen

    ring(ctx, on: ~D[2026-07-12])
    path = page(ctx.conn, "ZQX Ring Shop")
    hide(ctx, path)
    refute ending(ctx.conn, "Checking") == seen
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, ["ZQX", "90.00", id(path)])
  end

  test "somebody else's is there once it counts, and never an Alert", ctx do
    sync_after(ctx, day: 30)
    buy(ctx, "Sofa", amount: "-600", on: ~D[2026-07-12])
    sync_now(ctx)
    assert ["Checking may go below zero" <> _] = alerts(ctx.conn, "below")
    assert ending(ctx.ben, "Checking (ana's)") =~ "−"
    assert alerts(ctx.ben, "below") == []

    view = open(ctx.ben, ctx.paths["Checking"])
    view |> element("button", "Leave it out of my totals") |> render_click()
    assert ending(ctx.ben, "Checking") == nil
    stop_sharing(ctx.conn, ctx.paths["Savings"])
    assert ending(ctx.ben, "Savings") == nil
    assert ending(ctx.ben, "Bens")
  end
end
