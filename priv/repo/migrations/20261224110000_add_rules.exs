defmodule Spending.Repo.Migrations.AddRules do
  use Ecto.Migration

  def up do
    create table(:rules, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :position, :integer, null: false

      # What it matches: all that isn't null
      add :merchant, :text
      add :text, :text
      add :direction, :text
      add :min_amount, :numeric
      add :max_amount, :numeric
      # Without its Account it would match in every other one.
      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all)

      # What it sets
      add :category_id, references(:categories, type: :binary_id, on_delete: :restrict)
      add :tags, {:array, :text}
      add :new_name, :text
    end

    create index(:rules, [:user_id])
    create index(:rules, [:account_id])
    create index(:rules, [:category_id])

    create table(:rule_splits, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :rule_id, references(:rules, type: :binary_id, on_delete: :delete_all), null: false
      add :position, :integer, null: false

      add :category_id, references(:categories, type: :binary_id, on_delete: :restrict),
        null: false

      add :percent, :integer, null: false
    end

    create index(:rule_splits, [:rule_id])
    create index(:rule_splits, [:category_id])

    # What Rules gave a Transaction, apart from what its User decided about it. A
    # Category goes where the guessed one is.
    alter table(:transactions) do
      add :category_by_rule, :boolean, null: false, default: false
      add :merchant_by_rule, :text
      add :tags_by_rule, {:array, :text}
      # A digest of what the Rules last looked at. When it is another, they look again.
      add :ruled_from, :text
    end

    create table(:splits_by_rule, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :transaction_id, references(:transactions, type: :binary_id, on_delete: :delete_all),
        null: false

      add :position, :integer, null: false

      add :category_id, references(:categories, type: :binary_id, on_delete: :restrict),
        null: false

      add :amount, :numeric, null: false
    end

    create index(:splits_by_rule, [:transaction_id])
    create index(:splits_by_rule, [:category_id])

    alter table(:transaction_edits) do
      # Whether the splits, or that there are none, are the User's
      add :splits_chosen, :boolean, null: false, default: false
    end

    execute """
    UPDATE transaction_edits e SET splits_chosen = true
    WHERE EXISTS (SELECT FROM splits s WHERE s.transaction_id = e.transaction_id)
    """

    # The splits that count: the User's, or else those of a Rule. A refund goes back
    # to its purchase's Categories, whatever a Rule says.
    execute """
    CREATE VIEW counted_splits AS
    SELECT s.id, s.transaction_id, s.position, s.category_id, s.amount
    FROM splits s
    UNION ALL
    SELECT s.id, s.transaction_id, s.position, s.category_id, s.amount
    FROM splits_by_rule s
    WHERE NOT EXISTS (
        SELECT FROM transaction_edits e WHERE e.transaction_id = s.transaction_id AND e.splits_chosen
      )
      AND NOT EXISTS (SELECT FROM refunds r WHERE r.refund_id = s.transaction_id)
    """

    # As it was, but with the splits that count.
    execute """
    CREATE OR REPLACE VIEW transaction_parts AS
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
  end
end
