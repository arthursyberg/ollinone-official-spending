defmodule Spending.Repo.Migrations.AddFrozenAccounts do
  use Ecto.Migration

  # An Account without a User is one of a Deleted User's, kept for those it was shared
  # with. See Spending.UserDeletion.
  def up do
    alter table(:accounts), do: modify(:user_id, :binary_id, null: true)
  end

  def down do
    execute "DELETE FROM accounts WHERE user_id IS NULL"
    alter table(:accounts), do: modify(:user_id, :binary_id, null: false)
  end
end
