defmodule Spending.Repo.Migrations.AddAlerts do
  use Ecto.Migration

  def change do
    create table(:alerts, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :text, null: false
      add :subject, :text, null: false
      add :transaction_ids, {:array, :binary_id}, null: false, default: []
      add :dismissed, :boolean, null: false, default: false
    end

    create index(:alerts, [:user_id])

    # Without a row, a User has the defaults.
    create table(:alert_settings, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :off, {:array, :text}, null: false
      add :budget_percent, :integer, null: false
      add :bill_days, :integer, null: false
    end

    # An amount that is null is for none.
    create table(:alert_limits, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :kind, :text, primary_key: true
      add :currency, :text, primary_key: true
      add :amount, :numeric
    end
  end
end
