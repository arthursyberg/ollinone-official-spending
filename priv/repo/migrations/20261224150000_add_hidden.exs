defmodule Spending.Repo.Migrations.AddHidden do
  use Ecto.Migration

  def change do
    alter table(:transaction_edits) do
      # Its User keeps it from everyone the Account is shared with.
      add :hidden, :boolean, null: false, default: false
    end

    create index(:transaction_edits, [:transaction_id],
             where: "hidden",
             name: :transaction_edits_hidden_index
           )

    # Every Transaction that only its User sees: those they hid, and those that would
    # give one away. That is what is linked to it, and also what may be, as a link is
    # only guessed after a sync has saved both, and not at all when it is unsure. The User
    # brings one back by saying that it is no refund, no Transfer or another Account.
    #
    # The days are those in which `Spending.Refunds` and `Spending.Transfers` guess, and
    # `Spending.Matching` for the last one.
    #
    # It is a function so that PostgreSQL plans it once, and not again for each of the
    # many queries that leave these out.
    execute(
      """
      CREATE FUNCTION find_hidden_transactions() RETURNS SETOF uuid LANGUAGE plpgsql STABLE ROWS 20 AS $$
      BEGIN
      IF NOT EXISTS (SELECT FROM transaction_edits WHERE hidden) THEN RETURN; END IF;
      RETURN QUERY
      WITH hidden AS (
        SELECT t.id, t.account_id, a.user_id, a.currency, a.may_be, t.amount, t.date, t.pending,
          t.dropped_at, t.duplicate_of_id, lower(COALESCE(t.merchant, t.description)) AS name,
          e.no_transfer, EXISTS (SELECT FROM transfers x WHERE x.transaction_id = t.id) AS moved,
          EXISTS (SELECT FROM refunds r WHERE r.refund_id = t.id) AS pays_back
        FROM transaction_edits e
        JOIN transactions t ON t.id = e.transaction_id
        JOIN accounts a ON a.id = t.account_id
        WHERE e.hidden
      )
      SELECT h.id FROM hidden h

      UNION

      -- What pays it back
      SELECT r.refund_id FROM hidden h JOIN refunds r ON r.purchase_id = h.id

      UNION

      -- The other side of a Transfer
      SELECT x.transaction_id FROM hidden h JOIN transfers x ON x.other_id = h.id

      UNION

      -- What may pay it back, and isn't linked to anything
      SELECT t.id
      FROM hidden h
      JOIN transactions t ON t.account_id = h.account_id
        AND lower(COALESCE(t.merchant, t.description)) = h.name
        AND t.date BETWEEN h.date - 7 AND h.date + 180
        AND t.amount > 0 AND t.amount <= -h.amount
      LEFT JOIN transaction_edits e ON e.transaction_id = t.id
      WHERE h.dropped_at IS NULL AND t.dropped_at IS NULL
        AND e.refund_chosen IS NOT TRUE
        AND NOT EXISTS (SELECT FROM refunds r WHERE r.refund_id = t.id)
        AND NOT EXISTS (SELECT FROM transfers x WHERE x.transaction_id = t.id)

      UNION

      -- What may be the other side of a Transfer
      SELECT t.id
      FROM hidden h
      JOIN accounts a ON a.user_id = h.user_id AND a.id <> h.account_id AND a.currency = h.currency
      JOIN transactions t ON t.account_id = a.id AND t.amount = -h.amount
        AND CASE WHEN h.amount < 0 THEN t.date - h.date ELSE h.date - t.date END BETWEEN -3 AND 5
      LEFT JOIN transaction_edits e ON e.transaction_id = t.id
      LEFT JOIN categories g ON g.id = t.guessed_category_id
      LEFT JOIN categories gp ON gp.id = g.parent_id
      WHERE h.dropped_at IS NULL AND t.dropped_at IS NULL AND h.amount <> 0
        AND NOT h.no_transfer AND NOT h.moved AND NOT h.pays_back
        AND e.no_transfer IS NOT TRUE
        -- A paycheck is no Transfer.
        AND (t.amount < 0 OR (g.key IS DISTINCT FROM 'income' AND gp.key IS DISTINCT FROM 'income'))
        AND NOT EXISTS (SELECT FROM refunds r WHERE r.refund_id = t.id)
        AND NOT EXISTS (SELECT FROM transfers x WHERE x.transaction_id = t.id)

      UNION

      -- What may be the same one, in an Account of which it is asked whether it is this one
      SELECT t.id
      FROM hidden h
      JOIN accounts a ON a.user_id = h.user_id AND (h.account_id = ANY (a.may_be) OR a.id = ANY (h.may_be))
      JOIN transactions t ON t.account_id = a.id AND sign(t.amount) = sign(h.amount)
        AND CASE
          WHEN h.pending <> t.pending THEN
            abs(t.date - h.date) <= 10
            AND GREATEST(abs(t.amount), abs(h.amount)) <= 1.5 * LEAST(abs(t.amount), abs(h.amount))
          ELSE abs(t.date - h.date) <= 2 AND t.amount = h.amount
        END
      WHERE h.duplicate_of_id IS NULL AND t.dropped_at IS NULL;
      END
      $$
      """,
      "DROP FUNCTION find_hidden_transactions()"
    )

    execute(
      "CREATE VIEW hidden_transactions AS SELECT id AS transaction_id FROM find_hidden_transactions() id",
      "DROP VIEW hidden_transactions"
    )
  end
end
