defmodule Spending.Repo.Migrations.AddGoals do
  use Ecto.Migration

  def change do
    create table(:goals, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :position, :integer, null: false
      add :name, :text, null: false
      add :currency, :text, null: false
      add :amount, :numeric, null: false
      add :date, :date
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:goals, [:user_id])

    # The Accounts that count toward each
    create table(:goal_accounts, primary_key: false) do
      add :goal_id, references(:goals, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create index(:goal_accounts, [:account_id])
  end
end
