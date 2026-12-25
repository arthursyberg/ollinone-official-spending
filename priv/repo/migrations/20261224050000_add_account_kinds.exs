defmodule Spending.Repo.Migrations.AddAccountKinds do
  use Ecto.Migration

  # An Account that is already there gets its guess with its next sync.
  def change do
    alter table(:accounts) do
      add :guessed_kind, :text
      add :kind_unsure, :boolean, null: false, default: false
      add :sign_evidence, :integer, null: false, default: 0
      add :chosen_name, :text
      add :chosen_kind, :text
      add :chosen_owed_as, :text
      add :group, :text
    end
  end
end
