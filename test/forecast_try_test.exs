defmodule Spending.ForecastTryTest do
  @moduledoc "A one-off cost, or money coming in, is tried without changing anything, and the forecast stays the same."
  use SpendingWeb.ForecastCase, async: true

  test "the same data gives the same forecast, also after a restart", ctx do
    ctx = household(ctx)
    before = points(open(ctx.conn, "/forecast"))
    assert points(open(ctx.conn, "/forecast")) == before

    stop_spending(ctx.app)
    app = start_spending(database: ctx.app.database, hub: ctx.app.hub)
    assert points(open(sign_in(app, "ana"), "/forecast")) == before
  end

  test "a one-off cost, or money coming in, is tried without saving it", ctx do
    ctx = quiet(ctx, "100")
    add_account(ctx.conn, name: "Yen", currency: "JPY", starting_balance: "5000")
    view = open(ctx.conn, path(ctx))
    jar = Path.basename(ctx.account)

    try_out(view, way: "cost", amount_text: "150", date: "2026-08-05", account_id: jar)

    assert %{
             "Aug 4, 2026" => ["$100.00", "$100.00"],
             "Aug 5, 2026" => ["−$50.00", "$100.00"],
             "Jun 15, 2027" => ["−$50.00", "$100.00"]
           } = points(view)

    assert [jar, yen] = view |> rows() |> Enum.sort()
    assert jar =~ "It may go below zero around Aug 5, 2026."
    assert yen =~ "¥5,000"
    assert render(view) =~ "With a cost of $150.00 on Aug 5, 2026"

    # Another takes its place
    try_out(view, way: "credit", amount_text: "25", date: "2026-06-16")
    assert %{"Jun 16, 2026" => ["$125.00", "$100.00"]} = points(view)

    # Nobody else's page has it, nor this one when it is opened again
    assert %{"Jun 15, 2027" => ["$100.00"]} = points(open(ctx.conn, path(ctx)))
    refute shown(ctx.conn, "/transactions") =~ "25.00"
    assert alerts(ctx.conn, "below") == []

    view |> element("button", "Go back to without it") |> render_click()
    assert %{"Jun 15, 2027" => ["$100.00"]} = points(view)
  end

  test "what makes no sense can't be tried", ctx do
    quiet(ctx, "100")
    view = open(ctx.conn, "/forecast")

    for {fields, message} <- [
          {%{amount_text: ""}, "Fill this in"},
          {%{amount_text: "0"}, "Write an amount above zero"},
          {%{amount_text: "-5"}, "Write an amount like"},
          {%{date: ""}, "Fill this in"},
          {%{date: "2026-06-15"}, "Choose a day in the next 12 months"},
          {%{date: "2027-06-16"}, "Choose a day in the next 12 months"}
        ] do
      good = %{way: "cost", amount_text: "5", date: "2026-07-01"}
      assert try_out(view, Map.merge(good, fields)) =~ message
      assert %{"Jun 15, 2027" => ["$100.00"]} = points(view)
    end

    params = %{
      way: "cost",
      amount_text: "5",
      date: "2026-07-01",
      account_id: Ecto.UUID.generate()
    }

    assert render_submit(view, "try", %{"one_off" => params}) =~ "Choose one from the list"
  end
end
