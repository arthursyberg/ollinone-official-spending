defmodule Spending.Repo.Migrations.AddAutomaticSync do
  use Ecto.Migration

  def up do
    alter table(:users) do
      add :time_zone, :text
    end

    alter table(:simplefin_connections) do
      add :next_sync_at, :utc_datetime_usec
      add :syncing, :boolean, null: false, default: false
      add :failures, :integer, null: false, default: 0
      add :requested_at, {:array, :utc_datetime_usec}, null: false, default: []
    end

    # Those already there are due at once.
    execute "UPDATE simplefin_connections SET next_sync_at = inserted_at"

    alter table(:simplefin_connections) do
      modify :next_sync_at, :utc_datetime_usec, null: false
    end

    create index(:simplefin_connections, [:next_sync_at])

    alter table(:accounts) do
      add :source_connection_id, :text
      add :synced_at, :utc_datetime_usec
      add :complete_until, :utc_datetime_usec
      add :gaps, :map, null: false, default: fragment("'[]'::jsonb")
    end
  end

  def down do
    alter table(:accounts) do
      remove :source_connection_id
      remove :synced_at
      remove :complete_until
      remove :gaps
    end

    alter table(:simplefin_connections) do
      remove :next_sync_at
      remove :syncing
      remove :failures
      remove :requested_at
    end

    alter table(:users) do
      remove :time_zone
    end
  end
end
