defmodule Spending.Repo.Migrations.AddEdits do
  use Ecto.Migration

  def change do
    alter table(:transactions) do
      add :merchant, :text
    end

    alter table(:transaction_edits) do
      add :merchant, :text
      add :note, :text
      add :tags, {:array, :text}
    end

    create table(:last_changes, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :transaction_id,
          references(:transactions, type: :binary_id, on_delete: :delete_all),
          primary_key: true

      add :before, :map, null: false
    end

    create index(:last_changes, [:transaction_id])
  end
end
