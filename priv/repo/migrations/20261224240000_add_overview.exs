defmodule Spending.Repo.Migrations.AddOverview do
  use Ecto.Migration

  # Without names, a User has the Overview's sections as they come.
  def change do
    alter table(:users) do
      add :overview_order, {:array, :text}, null: false, default: []
      add :overview_hidden, {:array, :text}, null: false, default: []
    end
  end
end
