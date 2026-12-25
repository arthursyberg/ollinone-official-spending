defmodule Spending.Repo.Migrations.AddSimplefin do
  use Ecto.Migration

  def up do
    Oban.Migrations.up(version: 14)

    create table(:simplefin_connections, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :access_key, :binary, null: false
      add :history_from, :utc_datetime_usec
      add :first_synced_at, :utc_datetime_usec
      add :problem, :text
      add :errors, :map, null: false, default: fragment("'[]'::jsonb")
      timestamps(type: :utc_datetime_usec, updated_at: false)
    end

    create unique_index(:simplefin_connections, [:user_id, :token_hash])

    alter table(:accounts) do
      add :simplefin_connection_id,
          references(:simplefin_connections, type: :binary_id, on_delete: :nilify_all)

      add :source_id, :text
      add :institution, :text
      add :reported_balance, :numeric
      add :balance_at, :utc_datetime_usec
    end

    create unique_index(:accounts, [:simplefin_connection_id, :source_id])

    alter table(:transactions) do
      add :source_id, :text
      add :pending, :boolean, null: false, default: false
      add :posted_at, :utc_datetime_usec
      add :transacted_at, :utc_datetime_usec
    end

    create unique_index(:transactions, [:account_id, :source_id])
  end

  def down do
    alter table(:transactions) do
      remove :source_id
      remove :pending
      remove :posted_at
      remove :transacted_at
    end

    alter table(:accounts) do
      remove :simplefin_connection_id
      remove :source_id
      remove :institution
      remove :reported_balance
      remove :balance_at
    end

    drop table(:simplefin_connections)
    Oban.Migrations.down(version: 1)
  end
end
