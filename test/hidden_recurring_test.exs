defmodule Spending.HiddenRecurringTest do
  @moduledoc "Bills that are Hidden, or have a Hidden Transaction in them."
  use SpendingWeb.HiddenCase, async: true
  import SpendingWeb.RecurringCase, only: [bill: 2, names: 1]
  import SpendingWeb.HiddenCase, except: [names: 1]

  # The newest one of that name
  defp newest(ctx), do: page(ctx.conn, "ZQX Ring Shop")

  defp weekly(ctx, times, fun) do
    for n <- 1..times do
      if n > 1, do: sync_after(ctx, day: 7)
      fun.()
    end
  end

  test "one that is Hidden is found for its User alone", ctx do
    weekly(ctx, 3, fn ->
      ring(ctx)
      hide(ctx, newest(ctx))
    end)

    sync_after(ctx, day: 7)
    before = everything(ctx.ben)
    ring(ctx)
    hide(ctx, newest(ctx))
    path = newest(ctx)
    assert %{every: "Every week"} = bill(ctx.conn, "ZQX Ring Shop")

    assert_same(before, everything(ctx.ben))
    one = "/recurring/" <> id(path)
    assert_no_trace(ctx.ben, ["Ring Shop", "ZQX", "90.00", id(path)], [])
    assert_raise Spending.Access.NotFound, fn -> live(ctx.ben, one) end
  end

  test "a Hidden one among others changes nothing for them, nor does what is said about it",
       ctx do
    weekly(ctx, 4, fn -> ring(ctx) end)
    path = bill(ctx.ben, "ZQX Ring Shop").path
    correct(ctx, name: "Rings")
    assert names(ctx.ben) == ["Rings"]

    sync_after(ctx, day: 7)
    before = everything(ctx.ben)
    buy(ctx, "ZQX RING SHOP 0042", amount: "-111")
    sync_now(ctx)
    hide(ctx, newest(ctx))
    assert_same(before, everything(ctx.ben))

    # What its User says now may be about the Hidden one.
    correct(ctx, name: "Surprise", amount_text: "111")
    assert names(ctx.conn) == ["Surprise"]
    assert_no_trace(ctx.ben, ["Surprise", "111.00"], [path])
    assert names(ctx.ben) == ["ZQX Ring Shop"]
  end

  defp correct(ctx, fields) do
    [name] = names(ctx.conn)

    ctx.conn
    |> open(bill(ctx.conn, name).path)
    |> form("#recurring", recurring: fields)
    |> render_submit()
  end
end
