defmodule Spending.Repo.Migrations.AddReconnecting do
  use Ecto.Migration

  def change do
    alter table(:users) do
      # Hashes of the setup tokens of Connections that are gone
      add :used_tokens, {:array, :binary}, null: false, default: []
    end

    alter table(:accounts) do
      # Earlier Accounts that this one may be, and whether its User said it is none
      add :may_be, {:array, :binary_id}, null: false, default: []
      add :told_apart, :boolean, null: false, default: false
    end

    # SimpleFIN's ids for Accounts that come under another one now, or that their
    # User deleted: then there is no `account_id`.
    create table(:former_account_ids, primary_key: false) do
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :source_id, :text, primary_key: true
      add :account_id, references(:accounts, type: :binary_id, on_delete: :nilify_all)
    end

    create index(:former_account_ids, [:account_id])
  end
end
