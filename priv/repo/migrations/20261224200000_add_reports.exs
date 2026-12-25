defmodule Spending.Repo.Migrations.AddReports do
  use Ecto.Migration

  # A saved report is a search too, for another page.
  def change do
    alter table(:saved_filters) do
      add :page, :text, null: false, default: "transactions"
    end

    drop unique_index(:saved_filters, [:user_id, :name])
    create unique_index(:saved_filters, [:user_id, :page, :name])
  end
end
