defmodule Spending.HiddenYearTest do
  @moduledoc "The year in review and the age of money, for who a Transaction is Hidden from."
  use SpendingWeb.HiddenCase, async: true

  defp said(conn, selector),
    do: conn |> open("/year-in-review") |> query(selector) |> Enum.map(&text/1)

  test "what is Hidden is in the year and the age of money of its User alone", ctx do
    sync_after(ctx, day: 30)
    # Something spent in the last 30 days, long after what was there before
    buy(ctx, "Bakery", amount: "-10", on: ~D[2026-07-12])
    sync_now(ctx)
    before = everything(ctx.ben)
    seen = for selector <- [".highlights", ".age .amount"], do: said(ctx.ben, selector)
    assert [[_], ["At least " <> _]] = seen

    ring(ctx, on: ~D[2026-07-13])
    path = page(ctx.conn, "ZQX Ring Shop")
    refute said(ctx.ben, ".highlights") == hd(seen)
    refute said(ctx.ben, ".age .amount") == List.last(seen)

    hide(ctx, path)
    refute said(ctx.conn, ".highlights") == hd(seen)
    assert_same(before, everything(ctx.ben))
    assert_no_trace(ctx.ben, ["ZQX", "90.00", id(path)])
  end
end
