defmodule SpendingWeb.ForecastCase do
  @moduledoc """
  For tests of the forecast: `use SpendingWeb.ForecastCase, async: true`, on June 15 of
  2026, with what `SpendingWeb.RecurringCase` and `AlertCase` have. `ctx` gets its
  `account` from `household/1` or `quiet/3`, and the others read `/forecast`.
  """
  use ExUnit.CaseTemplate
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  import SpendingWeb.PendingCase, only: [query: 2]
  import SpendingWeb.RecurringCase, only: [repeat: 4, repeat: 5, text: 1]
  alias Spending.TestClock

  using do
    quote do
      use SpendingWeb.RecurringCase, async: true
      import SpendingWeb.{AlertCase, ForecastCase}
      import SpendingWeb.PendingCase, only: [open: 2]
    end
  end

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{app: app, conn: sign_in(app, "ana")}
  end

  # It has $500.00 now. Besides pay and rent, the last three times 30 days cost 90, 60
  # and 300, so 90 is typical, which is 3 a day.
  def household(ctx) do
    ctx = Map.put(ctx, :account, add_account(ctx.conn, name: "House", starting_balance: "-250"))
    first = ~w(2026-03-01 2026-04-01 2026-05-01 2026-06-01)
    repeat(ctx, "Pay", ["1000"], first, "credit")
    repeat(ctx, "Rent", ["700"], ~w(2026-03-05 2026-04-05 2026-05-05 2026-06-05))

    for {name, amount, day} <- [
          {"Groceries", "50", "2026-06-15"},
          {"Bakery", "40", "2026-05-17"},
          {"Shoes", "60", "2026-05-16"},
          {"Bike", "300", "2026-03-18"}
        ],
        do: add_transaction(ctx.conn, ctx.account, description: name, amount: amount, date: day)

    ctx
  end

  # An Account with that much now, and nothing that is typical
  def quiet(ctx, balance, fields \\ []),
    do:
      Map.put(
        ctx,
        :account,
        add_account(ctx.conn, [name: "Jar", starting_balance: balance] ++ fields)
      )

  def path(ctx), do: "/forecast?account=" <> Path.basename(ctx.account)

  # The chart's text form, by day
  def points(view) do
    for row <- query(view, "#forecast tbody tr"), into: %{} do
      amounts = for td <- LazyHTML.query(row, "td"), do: text(td)
      {row |> LazyHTML.query("th") |> text(), amounts}
    end
  end

  def rows(view), do: for(row <- query(view, "#forecasts li"), do: text(row))

  def try_out(view, fields),
    do: view |> form("#one-off", one_off: Map.new(fields)) |> render_submit()
end
