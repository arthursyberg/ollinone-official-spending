defmodule Spending.Repo.Migrations.SpeedUpParts do
  use Ecto.Migration

  # As it was, but most Transactions have neither splits nor a purchase that they pay
  # back, and their one part needs none of the rest worked out.
  def up do
    execute """
    CREATE OR REPLACE VIEW transaction_parts AS
    SELECT t.id AS transaction_id, 0 AS position,
      COALESCE(e.category_id, t.guessed_category_id) AS category_id, t.amount,
      NULL::uuid AS purchase_id, true AS with_purchase
    FROM transactions t
    LEFT JOIN transaction_edits e ON e.transaction_id = t.id
    WHERE NOT EXISTS (SELECT FROM refunds r WHERE r.refund_id = t.id)
      AND NOT EXISTS (SELECT FROM counted_splits s WHERE s.transaction_id = t.id)

    UNION ALL

    SELECT several.id, part.position, part.category_id, part.amount,
      p.id AS purchase_id, known.with_purchase
    FROM (
      SELECT refund_id AS id FROM refunds UNION SELECT transaction_id FROM counted_splits
    ) several
    JOIN transactions t ON t.id = several.id
    LEFT JOIN transaction_edits e ON e.transaction_id = t.id
    LEFT JOIN refunds r ON r.refund_id = t.id
    LEFT JOIN transactions p ON p.id = r.purchase_id
    LEFT JOIN transaction_edits pe ON pe.transaction_id = p.id
    CROSS JOIN LATERAL (
      SELECT true AS with_purchase UNION ALL SELECT false WHERE p.id IS NOT NULL
    ) known
    CROSS JOIN LATERAL (
      SELECT known.with_purchase AND p.id IS NOT NULL AND e.category_id IS NULL
        AND NOT EXISTS (SELECT FROM splits s WHERE s.transaction_id = t.id) AS as_purchase
    ) how
    CROSS JOIN LATERAL (
      SELECT COALESCE(sum(s.amount), 0) AS amount
      FROM counted_splits s
      WHERE s.transaction_id = CASE WHEN how.as_purchase THEN p.id ELSE t.id END
    ) taken
    CROSS JOIN LATERAL (
      -- What there is for the splits
      SELECT GREATEST(
        abs(t.amount) - CASE WHEN how.as_purchase THEN GREATEST(abs(p.amount) - taken.amount, 0) ELSE 0 END,
        0
      ) AS amount
    ) room
    CROSS JOIN LATERAL (
      SELECT 0 AS position,
        COALESCE(
          e.category_id,
          CASE WHEN known.with_purchase THEN COALESCE(pe.category_id, p.guessed_category_id) END,
          t.guessed_category_id
        ) AS category_id,
        sign(t.amount) * (abs(t.amount) - LEAST(taken.amount, room.amount)) AS amount
      UNION ALL
      SELECT s.position, s.category_id,
        sign(t.amount) * LEAST(s.amount, GREATEST(room.amount - s.before, 0))
      FROM (
        SELECT position, category_id, amount,
          sum(amount) OVER (ORDER BY position, id) - amount AS before
        FROM counted_splits
        WHERE transaction_id = CASE WHEN how.as_purchase THEN p.id ELSE t.id END
      ) s
    ) part
    """
  end

  def down do
    execute """
    CREATE OR REPLACE VIEW transaction_parts AS
    SELECT t.id AS transaction_id, part.position, part.category_id, part.amount,
      p.id AS purchase_id, known.with_purchase
    FROM transactions t
    LEFT JOIN transaction_edits e ON e.transaction_id = t.id
    LEFT JOIN refunds r ON r.refund_id = t.id
    LEFT JOIN transactions p ON p.id = r.purchase_id
    LEFT JOIN transaction_edits pe ON pe.transaction_id = p.id
    CROSS JOIN LATERAL (
      SELECT true AS with_purchase UNION ALL SELECT false WHERE p.id IS NOT NULL
    ) known
    CROSS JOIN LATERAL (
      SELECT known.with_purchase AND p.id IS NOT NULL AND e.category_id IS NULL
        AND NOT EXISTS (SELECT FROM splits s WHERE s.transaction_id = t.id) AS as_purchase
    ) how
    CROSS JOIN LATERAL (
      SELECT COALESCE(sum(s.amount), 0) AS amount
      FROM counted_splits s
      WHERE s.transaction_id = CASE WHEN how.as_purchase THEN p.id ELSE t.id END
    ) taken
    CROSS JOIN LATERAL (
      -- What there is for the splits
      SELECT GREATEST(
        abs(t.amount) - CASE WHEN how.as_purchase THEN GREATEST(abs(p.amount) - taken.amount, 0) ELSE 0 END,
        0
      ) AS amount
    ) room
    CROSS JOIN LATERAL (
      SELECT 0 AS position,
        COALESCE(
          e.category_id,
          CASE WHEN known.with_purchase THEN COALESCE(pe.category_id, p.guessed_category_id) END,
          t.guessed_category_id
        ) AS category_id,
        sign(t.amount) * (abs(t.amount) - LEAST(taken.amount, room.amount)) AS amount
      UNION ALL
      SELECT s.position, s.category_id,
        sign(t.amount) * LEAST(s.amount, GREATEST(room.amount - s.before, 0))
      FROM (
        SELECT position, category_id, amount,
          sum(amount) OVER (ORDER BY position, id) - amount AS before
        FROM counted_splits
        WHERE transaction_id = CASE WHEN how.as_purchase THEN p.id ELSE t.id END
      ) s
    ) part
    """
  end
end
