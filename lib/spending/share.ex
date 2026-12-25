defmodule Spending.Share do
  @moduledoc """
  That an Account's owner lets another User look at it. `counted` is whether that
  User has it in their own totals. See `Spending.Sharing`.
  """
  use Ecto.Schema
  alias Spending.{Account, User}

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "shares" do
    belongs_to :account, Account, primary_key: true
    belongs_to :user, User, primary_key: true
    field :counted, :boolean, default: false
    field :inserted_at, :utc_datetime_usec
  end
end
