defmodule Spending.Repo.Migrations.SpeedUpLinks do
  use Ecto.Migration

  # The views `transfers` and `refunds` say the same as before, but start from what is
  # linked, which has indexes, and no longer from every Transaction there is. What is
  # Hidden is found with them several times whenever something is saved.
  def change do
    execute(
      """
      CREATE OR REPLACE VIEW transfers AS
      SELECT side.transaction_id, side.other_id, l.chosen
      FROM (
        SELECT d.id, d.account_id, e.transfer_to_id AS to_id, true AS chosen
        FROM transaction_edits e
        JOIN transactions d ON d.id = e.transaction_id
        WHERE e.transfer_to_id IS NOT NULL AND e.no_transfer IS NOT TRUE
          AND d.amount < 0 AND d.dropped_at IS NULL
        UNION ALL
        SELECT d.id, d.account_id, d.guessed_transfer_to_id, false
        FROM transactions d
        LEFT JOIN transaction_edits e ON e.transaction_id = d.id
        WHERE d.guessed_transfer_to_id IS NOT NULL AND e.transfer_to_id IS NULL
          AND e.no_transfer IS NOT TRUE AND d.amount < 0 AND d.dropped_at IS NULL
      ) l
      JOIN transactions linked ON linked.id = l.to_id
      JOIN transactions c ON c.id = COALESCE(linked.duplicate_of_id, linked.id)
      LEFT JOIN transaction_edits ce ON ce.transaction_id = c.id
      CROSS JOIN LATERAL (VALUES (l.id, c.id), (c.id, l.id)) side (transaction_id, other_id)
      WHERE c.amount > 0 AND l.account_id <> c.account_id
        AND c.dropped_at IS NULL AND ce.no_transfer IS NOT TRUE
      """,
      """
      CREATE OR REPLACE VIEW transfers AS
      SELECT side.transaction_id, side.other_id, e.transfer_to_id IS NOT NULL AS chosen
      FROM transactions d
      LEFT JOIN transaction_edits e ON e.transaction_id = d.id
      JOIN transactions linked ON linked.id = COALESCE(e.transfer_to_id, d.guessed_transfer_to_id)
      JOIN transactions c ON c.id = COALESCE(linked.duplicate_of_id, linked.id)
      LEFT JOIN transaction_edits ce ON ce.transaction_id = c.id
      CROSS JOIN LATERAL (VALUES (d.id, c.id), (c.id, d.id)) side (transaction_id, other_id)
      WHERE d.amount < 0 AND c.amount > 0 AND d.account_id <> c.account_id
        AND d.dropped_at IS NULL AND c.dropped_at IS NULL
        AND e.no_transfer IS NOT TRUE AND ce.no_transfer IS NOT TRUE
      """
    )

    execute(
      """
      CREATE OR REPLACE VIEW refunds AS
      SELECT l.id AS refund_id, p.id AS purchase_id
      FROM (
        SELECT t.id, e.refund_of_id AS of_id
        FROM transaction_edits e
        JOIN transactions t ON t.id = e.transaction_id
        WHERE e.refund_of_id IS NOT NULL AND e.refund_chosen
          AND t.amount > 0 AND t.dropped_at IS NULL
        UNION ALL
        SELECT t.id, t.guessed_refund_of_id
        FROM transactions t
        LEFT JOIN transaction_edits e ON e.transaction_id = t.id
        WHERE t.guessed_refund_of_id IS NOT NULL AND e.refund_chosen IS NOT TRUE
          AND t.amount > 0 AND t.dropped_at IS NULL
      ) l
      JOIN transactions linked ON linked.id = l.of_id
      JOIN transactions p ON p.id = COALESCE(linked.duplicate_of_id, linked.id)
      WHERE p.amount < 0 AND p.dropped_at IS NULL
      """,
      """
      CREATE OR REPLACE VIEW refunds AS
      SELECT t.id AS refund_id, p.id AS purchase_id
      FROM transactions t
      LEFT JOIN transaction_edits e ON e.transaction_id = t.id
      JOIN transactions linked
        ON linked.id = CASE WHEN e.refund_chosen THEN e.refund_of_id ELSE t.guessed_refund_of_id END
      JOIN transactions p ON p.id = COALESCE(linked.duplicate_of_id, linked.id)
      WHERE t.amount > 0 AND p.amount < 0 AND t.dropped_at IS NULL AND p.dropped_at IS NULL
      """
    )
  end
end
