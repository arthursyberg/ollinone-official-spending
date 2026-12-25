defmodule SpendingWeb.SpeedCase do
  @moduledoc """
  For tests of speed: `use SpendingWeb.SpeedCase, async: true`. It is June 15, 2026. Ana
  (`ctx.ana`) has ten years of Transactions in two Accounts (`ctx.accounts`) she shares
  with Ben (`ctx.ben`), some of them split, paid back, tagged or Hidden.
  """
  use ExUnit.CaseTemplate
  import SpendingWeb.AppCase
  alias Spending.{TestClock, TestDatabase}

  # Work that is always the same, about 0.05 seconds, to compare with, so that a busy
  # machine fails nothing
  @same "SELECT count(*) FROM generate_series(1, 1000000)"

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.SpeedCase
      setup :ten_years
    end
  end

  def ten_years(ctx) do
    app = ctx[:app] || start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    [ana, ben] = for name <- ["ana", "ben"], do: sign_in(app, name)

    accounts =
      for name <- ["Checking", "Card"] do
        account = add_account(ana, name: name)
        add_transaction(ana, account, description: "Firstzqx", category: "Groceries")
        share(ana, account, "ben")
        account
      end

    fill(app, Enum.map_join(accounts, ",", &Path.basename/1))
    %{app: app, ana: ana, ben: ben, accounts: accounts}
  end

  @doc "Whether that takes less than `most` times the work that is always the same, once in five."
  def quick?(app, most, work) do
    Enum.any?(1..5, fn _ ->
      same = timed(fn -> TestDatabase.query!(app.database, @same) end)
      timed(work) < most * same
    end)
  end

  defp timed(work), do: work |> :timer.tc() |> elem(0)

  # Straight into the database, as typing them would take hours.
  defp fill(app, ids) do
    for sql <- [
          """
          INSERT INTO transactions (id, account_id, date, amount, description, merchant,
            guessed_category_id, category_unsure, inserted_at)
          SELECT gen_random_uuid(), ('{#{ids}}'::uuid[])[n % 2 + 1],
            date '2016-06-15' + n / 14,
            (CASE WHEN n % 50 = 1 THEN 1 ELSE -1 END) * (1 + (n * 37 % 20000) / 100.0),
            'POSZQX ZQXSHOP ' || n % 400, 'Zqxshop ' || n % 400,
            (SELECT id FROM categories ORDER BY id OFFSET n % 40 LIMIT 1), n % 50 = 0, now()
          FROM generate_series(1, 50000) n
          """,
          """
          INSERT INTO transaction_edits (transaction_id, note, tags, splits_chosen, hidden)
          SELECT id, 'zqxnote' || amount, '{zqxholiday}', true, row_number() OVER () <= 20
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
