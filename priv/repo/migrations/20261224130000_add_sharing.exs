defmodule Spending.Repo.Migrations.AddSharing do
  use Ecto.Migration

  def up do
    # Who may look at whose Account
    create table(:shares, primary_key: false) do
      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      # Whether the one it is shared with has it in their own totals
      add :counted, :boolean, null: false, default: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:shares, [:user_id])

    alter table(:users) do
      # Of two with one username, the Hub gave it last to the one who used it last.
      add :signed_in_at, :utc_datetime_usec
    end

    # As it was, but a refund has its parts twice: with the Categories of its purchase,
    # and without, for who can't see that purchase. `Spending.Access.parts/1` chooses.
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

  def down do
    execute "DROP VIEW transaction_parts"

    execute """
    CREATE VIEW transaction_parts AS
    SELECT t.id AS transaction_id, part.position, part.category_id, part.amount
    FROM transactions t
    LEFT JOIN transaction_edits e ON e.transaction_id = t.id
    LEFT JOIN refunds r ON r.refund_id = t.id
    LEFT JOIN transactions p ON p.id = r.purchase_id
    LEFT JOIN transaction_edits pe ON pe.transaction_id = p.id
    CROSS JOIN LATERAL (
      SELECT p.id IS NOT NULL AND e.category_id IS NULL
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
        COALESCE(e.category_id, pe.category_id, p.guessed_category_id, t.guessed_category_id) AS category_id,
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

    alter table(:users), do: remove(:signed_in_at)
    drop table(:shares)
  end
end
