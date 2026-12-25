defmodule Spending.Repo.Migrations.AddClosedAccounts do
  use Ecto.Migration

  def change do
    alter table(:accounts) do
      add :closed, :boolean, null: false, default: false
    end
  end
end
