defmodule Spending.Repo.Migrations.AddAccounts do
  use Ecto.Migration

  def change do
    create table(:accounts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :currency, :text, null: false
      # numeric without a scale keeps every digit.
      add :starting_balance, :numeric, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:accounts, [:user_id])

    create table(:transactions, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        null: false

      add :date, :date, null: false
      add :amount, :numeric, null: false
      add :description, :text, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:transactions, [:account_id, :date])
  end
end
