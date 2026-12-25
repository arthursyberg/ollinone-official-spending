defmodule Spending.Repo.Migrations.AddReceipts do
  use Ecto.Migration

  def change do
    create table(:receipts, primary_key: false) do
      # Also the name of its file
      add :id, :binary_id, primary_key: true

      add :transaction_id,
          references(:transactions, type: :binary_id, on_delete: :delete_all),
          null: false

      add :type, :text, null: false
      add :size, :integer, null: false
      add :removed, :boolean, null: false, default: false
      # No reference, as it says so also once that one is gone.
      add :merged_from_id, :binary_id
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create index(:receipts, [:transaction_id])

    # Files that no receipt has. See Spending.Receipts.
    create table(:unused_files, primary_key: false) do
      add :id, :binary_id, primary_key: true
    end

    # Here, so that a receipt can't go in any way that forgets its file.
    execute(
      """
      CREATE FUNCTION forget_receipt_file() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN
        INSERT INTO unused_files (id) VALUES (OLD.id) ON CONFLICT DO NOTHING;
        RETURN NULL;
      END
      $$
      """,
      "DROP FUNCTION forget_receipt_file()"
    )

    execute(
      """
      CREATE TRIGGER forget_receipt_file AFTER DELETE ON receipts
      FOR EACH ROW EXECUTE FUNCTION forget_receipt_file()
      """,
      "DROP TRIGGER forget_receipt_file ON receipts"
    )
  end
end
