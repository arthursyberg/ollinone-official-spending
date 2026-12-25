defmodule Spending.Repo.Migrations.AddBudgets do
  use Ecto.Migration

  def change do
    create table(:budgets, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :currency, :text, null: false
      add :kind, :text, null: false
      # From when on what is left goes on to the next month, if it does
      add :rolls_since, :date
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:budgets, [:user_id])

    # The Accounts that each covers
    create table(:budget_accounts, primary_key: false) do
      add :budget_id, references(:budgets, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create index(:budget_accounts, [:account_id])

    # What may go to a Category each month, from the month with that day in it until the
    # next one that is said for it
    create table(:budget_limits, primary_key: false) do
      add :budget_id, references(:budgets, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :category_id, references(:categories, type: :binary_id), primary_key: true
      add :since, :date, primary_key: true
      add :amount, :numeric, null: false
    end

    create index(:budget_limits, [:category_id])

    # Who else may look at which
    create table(:budget_shares, primary_key: false) do
      add :budget_id, references(:budgets, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:budget_shares, [:user_id])
  end
end
