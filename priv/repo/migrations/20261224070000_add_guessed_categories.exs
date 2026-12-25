defmodule Spending.Repo.Migrations.AddGuessedCategories do
  use Ecto.Migration

  def change do
    alter table(:transactions) do
      add :guessed_category_id, references(:categories, type: :binary_id, on_delete: :restrict)
      add :category_unsure, :boolean, null: false, default: false
      # The name the guess was made from. With another one, it is made again.
      add :guessed_from, :text
    end

    create index(:transactions, [:guessed_category_id])

    alter table(:transaction_edits) do
      # When the User chose the Category: their latest choice is what is learned.
      add :category_at, :utc_datetime_usec
    end
  end
end
