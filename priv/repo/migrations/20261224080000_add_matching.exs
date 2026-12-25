defmodule Spending.Repo.Migrations.AddMatching do
  use Ecto.Migration

  def change do
    alter table(:transactions) do
      # When the bank no longer had a Pending one. It is kept in case it comes
      # back or settles late, but nobody sees it and it doesn't count.
      add :dropped_at, :utc_datetime_usec
      # The one its User said this is the same as. Then it is dropped too.
      add :duplicate_of_id, references(:transactions, type: :binary_id, on_delete: :delete_all)
    end

    create index(:transactions, [:duplicate_of_id])

    create index(:transactions, [:account_id],
             where: "pending",
             name: :transactions_pending_index
           )

    # `gone_id` is no longer in the bank's answers, and may have become `came_id`.
    create table(:possible_duplicates, primary_key: false) do
      add :gone_id, references(:transactions, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :came_id, references(:transactions, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :answered, :boolean, null: false, default: false
    end

    create index(:possible_duplicates, [:came_id])
  end
end
