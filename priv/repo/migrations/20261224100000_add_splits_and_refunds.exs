defmodule Spending.Repo.Migrations.AddSplitsAndRefunds do
  use Ecto.Migration

  def change do
    # What a User took off a Transaction for another Category. What is left has its own.
    create table(:splits, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :transaction_id,
          references(:transaction_edits,
            column: :transaction_id,
            type: :binary_id,
            on_delete: :delete_all
          ),
          null: false

      add :position, :integer, null: false

      add :category_id, references(:categories, type: :binary_id, on_delete: :restrict),
        null: false

      # Without a sign: it goes the way of its Transaction.
      add :amount, :numeric, null: false
    end

    create index(:splits, [:transaction_id])
    create index(:splits, [:category_id])

    alter table(:transactions) do
      # The purchase that it is guessed to pay back
      add :guessed_refund_of_id,
          references(:transactions, type: :binary_id, on_delete: :nilify_all)
    end

    alter table(:transaction_edits) do
      # Whether the User said what it pays back, which may be nothing
      add :refund_chosen, :boolean, null: false, default: false
      add :refund_of_id, references(:transactions, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:transactions, [:guessed_refund_of_id])
    create index(:transaction_edits, [:refund_of_id])

    # For finding the purchases at the shop of each refund, after every change
    create index(:transactions, [:account_id, "lower(COALESCE(merchant, description))", :date],
             name: :transactions_shop_index
           )

    # Which refund pays back which purchase, as it counts now. A purchase that its User
    # said is the same as another is that one, and one that the bank dropped is none.
    execute(
      """
      CREATE VIEW refunds AS
      SELECT t.id AS refund_id, p.id AS purchase_id
      FROM transactions t
      LEFT JOIN transaction_edits e ON e.transaction_id = t.id
      JOIN transactions linked
        ON linked.id = CASE WHEN e.refund_chosen THEN e.refund_of_id ELSE t.guessed_refund_of_id END
      JOIN transactions p ON p.id = COALESCE(linked.duplicate_of_id, linked.id)
      WHERE t.amount > 0 AND p.amount < 0 AND t.dropped_at IS NULL AND p.dropped_at IS NULL
      """,
      "DROP VIEW refunds"
    )

    # Every Transaction by Category. Its parts always add up to its amount: each split
    # takes what it says for as long as there is some, and position 0 is what is left.
    #
    # A refund whose User chose nothing for it goes back to the Categories of its
    # purchase: first to what was left there, then to its splits.
    execute(
      """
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
        FROM splits s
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
          FROM splits
          WHERE transaction_id = CASE WHEN how.as_purchase THEN p.id ELSE t.id END
        ) s
      ) part
      """,
      "DROP VIEW transaction_parts"
    )
  end
end
