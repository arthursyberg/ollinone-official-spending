defmodule Spending.ReportsSpeedTest do
  @moduledoc "Reports and their files with ten years of Transactions."
  use SpendingWeb.SpeedCase, async: true

  # Each takes a third of that or less.
  @most 60

  test "stay quick, for who the Accounts belong to and for who they are shared with", ctx do
    ids = Enum.map(ctx.accounts, &Path.basename/1)
    decade = %{period: "days", from: "2016-07-01", to: "2026-06-15"}

    # A connection that had a query a few times may get one plan for whatever it asks,
    # which takes minutes. Here it would at once, if Spending let it.
    [[name]] = TestDatabase.query!(ctx.app.database, "SELECT current_database()")
    generic = "ALTER DATABASE #{name} SET plan_cache_mode = force_generic_plan"
    TestDatabase.query!(ctx.app.database, generic)
    stop_spending(ctx.app)
    app = start_spending(database: ctx.app.database, hub: ctx.app.hub)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    [ana, ben] = for name <- ["ana", "ben"], do: sign_in(app, name)

    for {conn, fields} <- [{ana, %{compare: "year"}}, {ben, decade}] do
      query = "?" <> URI.encode_query(Map.put(fields, :account, Enum.join(ids, "\n")))
      page = fn -> {:ok, _, _} = live(conn, "/reports" <> query) end
      assert quick?(app, @most, page), "/reports#{query} is slow"

      for file <- ["/reports.csv", "/reports.pdf"] do
        got = fn -> assert get(conn, file <> query).status == 200 end
        assert quick?(app, @most, got), "#{file}#{query} is slow"
      end
    end

    for conn <- [ana, ben] do
      page = fn -> {:ok, _, _} = live(conn, "/year-in-review") end
      assert quick?(app, @most, page), "/year-in-review is slow"
    end

    # All 50,000, a few at a time
    all = fn ->
      body = get(ana, "/transactions.csv?account=all").resp_body
      assert length(String.split(body, "\r\n", trim: true)) > 50_000
    end

    assert quick?(app, 4 * @most, all)
  end
end
