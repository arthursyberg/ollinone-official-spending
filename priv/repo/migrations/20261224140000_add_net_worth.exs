defmodule Spending.Repo.Migrations.AddNetWorth do
  use Ecto.Migration

  def change do
    # What each bank reported, whenever that changed
    create table(:balances, primary_key: false) do
      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :at, :utc_datetime_usec, primary_key: true
      add :reported, :numeric, null: false
    end

    execute(
      """
      INSERT INTO balances (account_id, at, reported)
      SELECT id, COALESCE(synced_at, inserted_at), reported_balance
      FROM accounts WHERE reported_balance IS NOT NULL
      """,
      ""
    )

    create table(:holdings, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        null: false

      add :symbol, :text
      add :name, :text, null: false
      add :currency, :text, null: false
      add :shares, :numeric
      add :value, :numeric
    end

    create index(:holdings, [:account_id])

    alter table(:accounts) do
      # Percent a year, and what its User says they pay
      add :interest_rate, :numeric
      add :monthly_payment, :numeric
    end

    create table(:possessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :currency, :text, null: false
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create index(:possessions, [:user_id])

    create table(:possession_values, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :possession_id, references(:possessions, type: :binary_id, on_delete: :delete_all),
        null: false

      add :date, :date, null: false
      add :amount, :numeric, null: false
    end

    create unique_index(:possession_values, [:possession_id, :date])
  end
end
