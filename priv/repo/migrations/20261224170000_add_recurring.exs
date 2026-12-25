defmodule Spending.Repo.Migrations.AddRecurring do
  use Ecto.Migration

  def change do
    # What a User said about a Recurring Transaction. Those they said nothing about are
    # found again each time and stored nowhere.
    create table(:recurring_choices, primary_key: false) do
      add :id, :binary_id, primary_key: true

      add :account_id, references(:accounts, type: :binary_id, on_delete: :delete_all),
        null: false

      add :dismissed, :boolean, null: false, default: false
      add :name, :text
      add :cadence, :text
      add :amount, :numeric
      add :date, :date
      add :chosen_at, :utc_datetime_usec, null: false
    end

    create index(:recurring_choices, [:account_id])

    # The Transactions it was then found from, by which it is known again
    create table(:recurring_choice_transactions, primary_key: false) do
      add :choice_id, references(:recurring_choices, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :transaction_id, references(:transactions, type: :binary_id, on_delete: :delete_all),
        primary_key: true
    end

    create index(:recurring_choice_transactions, [:transaction_id])
  end
end
