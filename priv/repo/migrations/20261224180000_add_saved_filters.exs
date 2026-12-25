defmodule Spending.Repo.Migrations.AddSavedFilters do
  use Ecto.Migration

  def change do
    create table(:saved_filters, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :text, null: false
      # Without the one Account, it would find far more than it was saved for.
      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all)
      add :category_id, references(:categories, type: :binary_id, on_delete: :delete_all)
      add :settings, :map, null: false
    end

    create unique_index(:saved_filters, [:user_id, :name])
    create index(:saved_filters, [:account_id])
    create index(:saved_filters, [:category_id])
  end
end
