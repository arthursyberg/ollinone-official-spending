defmodule Spending.FormerAccountId do
  @moduledoc """
  A SimpleFIN id under which an Account came once: it comes under another now, or
  its User deleted it, and then there is no `account`. See `Spending.SameAccounts`.
  """
  use Ecto.Schema
  alias Spending.{Account, User}

  @primary_key false
  @foreign_key_type :binary_id

  schema "former_account_ids" do
    belongs_to :user, User, primary_key: true
    field :source_id, :string, primary_key: true
    belongs_to :account, Account
  end
end
