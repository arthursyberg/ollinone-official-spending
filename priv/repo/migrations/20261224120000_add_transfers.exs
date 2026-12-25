defmodule Spending.Repo.Migrations.AddTransfers do
  use Ecto.Migration

  def change do
    alter table(:users) do
      # The day of the month on which theirs starts. A shorter month has it on its last.
      add :month_start, :integer, null: false, default: 1
    end

    create constraint(:users, :month_start_is_a_day, check: "month_start BETWEEN 1 AND 31")

    alter table(:transactions) do
      # On a Debit: the Credit that it is guessed to have become
      add :guessed_transfer_to_id,
          references(:transactions, type: :binary_id, on_delete: :nilify_all)
    end

    alter table(:transaction_edits) do
      # What the User said: that it is no Transfer, or on a Debit, which Credit it became
      add :no_transfer, :boolean, null: false, default: false
      add :transfer_to_id, references(:transactions, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:transactions, [:guessed_transfer_to_id])
    create index(:transaction_edits, [:transfer_to_id])

    # Both sides of every Transfer, as it counts now. As in the view `refunds`, one that
    # its User said is the same as another is that one, and one that was dropped is none.
    execute(
      """
      CREATE VIEW transfers AS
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
      """,
      "DROP VIEW transfers"
    )
  end
end
