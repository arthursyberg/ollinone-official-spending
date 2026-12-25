defmodule Spending.ForecastWarningsTest do
  @moduledoc "The warning before an Account goes below zero, in the forecast and as an Alert."
  use SpendingWeb.ForecastCase, async: true

  test "one that may go below zero is warned about, in time to move money", ctx do
    ctx = quiet(ctx, "230")
    repeat(ctx, "Water", ["50"], ~w(2026-03-20 2026-04-20 2026-05-20))
    # 80 now, 30 from June 20 on, and below zero from July 20 on
    view = open(ctx.conn, "/forecast")
    assert [row] = rows(view)
    assert row =~ "It may go below zero around Jul 20, 2026."
    assert %{"Jul 20, 2026" => ["−$20.00"]} = points(view)
    assert alerts(ctx.conn, "below") == []

    TestClock.advance(ctx.app.clock, day: 5)
    text = "Jar may go below zero around Jul 20, 2026. This is an estimate."
    assert alerts(ctx.conn, "below") == [text]
    assert has_element?(open(ctx.conn, "/alerts"), "#alerts a[href='#{path(ctx)}']")

    # Money is moved in time
    add_transaction(ctx.conn, ctx.account, amount: "2000", direction: "credit")
    assert alerts(ctx.conn, "below") == []
  end

  test "an Alert for it is there once, and can be turned off", ctx do
    ctx = quiet(ctx, "170")
    repeat(ctx, "Water", ["50"], ~w(2026-03-20 2026-04-20 2026-05-20))
    assert ["Jar may go below zero around Jun 20, 2026" <> _] = alerts(ctx.conn, "below")
    dismiss(ctx.conn, "below")
    TestClock.advance(ctx.app.clock, day: 1)
    assert alerts(ctx.conn, "below") == []

    other = quiet(ctx, "170", name: "Pot")
    repeat(other, "Power", ["50"], ~w(2026-03-20 2026-04-20 2026-05-20))
    assert ["Pot may" <> _] = alerts(ctx.conn, "below")
    choose(ctx.conn, on: ["", "low"])
    assert alerts(ctx.conn, "below") == []
  end

  test "what is owed on a card is no warning, nor is what is below zero already", ctx do
    ctx = quiet(ctx, "-10")
    repeat(ctx, "Water", ["50"], ~w(2026-03-20 2026-04-20 2026-05-20))
    assert [row] = rows(open(ctx.conn, "/forecast"))
    assert row =~ "It is below zero now."
    assert alerts(ctx.conn, "below") == []

    kind = fn kind ->
      ctx.conn
      |> open(ctx.account <> "/edit")
      |> form("form", account: %{chosen_kind: kind})
      |> render_submit()
    end

    kind.("card")
    assert [row] = rows(open(ctx.conn, "/forecast"))
    refute row =~ "below zero"
    assert row =~ "$760.00 owed"

    for owned <- ["loan", "investment"] do
      kind.(owned)
      view = open(ctx.conn, "/forecast")
      assert rows(view) == []
      assert render(view) =~ "Loans and investments have no forecast"
    end
  end
end
