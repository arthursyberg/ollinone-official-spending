defmodule Spending.SearchSpeedTest do
  @moduledoc "Search and Budgets with ten years of Transactions, some of them split, paid back, tagged or Hidden."
  use SpendingWeb.AppCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 4, share_budget: 3]

  # Compared with work that is always the same, about 0.05 seconds, so that a busy
  # machine fails nothing. Each search, with the page loaded twice, takes about ten
  # times that. One that looks through all Transactions for each of them takes far more.
  @most 40
  @same "SELECT count(*) FROM generate_series(1, 1000000)"

  test "stays quick, for who the Accounts belong to and for who they are shared with" do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    [ana, ben] = for name <- ["ana", "ben"], do: sign_in(app, name)

    accounts =
      for name <- ["Checking", "Card"] do
        account = add_account(ana, name: name)
        add_transaction(ana, account, description: "First", category: "Groceries")
        share(ana, account, "ben")
        account
      end

    fields = [rolls: "true", kind: "all"]
    budget = add_budget(ana, accounts, %{"Groceries" => "100", "Gifts" => "50"}, fields)
    share_budget(ana, budget, "ben")
    ten_years(app)
    # As if they had been there all along
    for {table, field} <- [{"budgets", "rolls_since"}, {"budget_limits", "since"}],
        do: TestDatabase.query!(app.database, "UPDATE #{table} SET #{field} = '2016-06-01'")

    for conn <- [ana, ben] do
      {:ok, view, _} = live(conn, "/transactions")
      view |> element("button", "More filters") |> render_click()
      groceries = option(view, "Groceries")

      for {search, found} <- [
            {%{text: "shop 39"}, true},
            {%{text: "grocer"}, true},
            {%{text: "o"}, true},
            {%{text: "no such thing"}, false},
            {%{category: groceries}, true},
            {%{tag: "holiday", least: "100"}, true},
            {%{from: "2020-01-01", to: "2020-02-01"}, true},
            # Only Ana can answer it.
            {%{review: "yes"}, conn == ana}
          ] do
        search = "?" <> URI.encode_query(Map.put(search, :account, "all"))
        {:ok, view, _} = live(conn, "/transactions" <> search)
        assert has_element?(view, "#transactions li") == found, search

        assert Enum.any?(1..5, fn _ -> quick?(app, conn, "/transactions" <> search) end),
               search <> " is slow"
      end

      for path <- ["/budgets", "/budgets/new"],
          do: assert(Enum.any?(1..5, fn _ -> quick?(app, conn, path) end), path <> " is slow")
    end
  end

  defp quick?(app, conn, path) do
    same = timed(fn -> TestDatabase.query!(app.database, @same) end)
    timed(fn -> {:ok, _, _} = live(conn, path) end) < @most * same
  end

  defp timed(work), do: work |> :timer.tc() |> elem(0)

  # Straight into the database, as typing them would take hours.
  defp ten_years(app) do
    for sql <- [
          """
          INSERT INTO transactions (id, account_id, date, amount, description, merchant,
            guessed_category_id, category_unsure, inserted_at)
          SELECT gen_random_uuid(), (SELECT id FROM accounts ORDER BY id OFFSET n % 2 LIMIT 1),
            date '2016-06-15' + n / 14,
            (CASE WHEN n % 50 = 1 THEN 1 ELSE -1 END) * (1 + (n * 37 % 20000) / 100.0),
            'POS SHOP ' || n % 400, 'Shop ' || n % 400,
            (SELECT id FROM categories ORDER BY id OFFSET n % 40 LIMIT 1), n % 50 = 0, now()
          FROM generate_series(1, 50000) n
          """,
          """
          INSERT INTO transaction_edits (transaction_id, note, tags, splits_chosen, hidden)
          SELECT id, 'note ' || amount, '{holiday}', true, row_number() OVER () <= 20
          FROM transactions WHERE description LIKE '%7'
          """,
          """
          INSERT INTO splits (id, transaction_id, position, category_id, amount)
          SELECT gen_random_uuid(), e.transaction_id, 1, (SELECT id FROM categories LIMIT 1), 0.5
          FROM transaction_edits e WHERE e.note LIKE '%5%'
          """,
          """
          UPDATE transactions t SET guessed_refund_of_id =
            (SELECT p.id FROM transactions p WHERE p.amount < -100 LIMIT 1)
          WHERE t.amount BETWEEN 0 AND 100
          """,
          "ANALYZE"
        ],
        do: TestDatabase.query!(app.database, sql)
  end
end
