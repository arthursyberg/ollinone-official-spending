defmodule Spending.Connection do
  @moduledoc """
  A SimpleFIN Connection. Get one through `Spending.Access` or
  `Spending.Connections`. Only `Spending.Sync` reads its access key.
  """
  use Ecto.Schema
  alias Spending.{Account, Encryption, SimpleFIN, User}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "simplefin_connections" do
    # Tells a token this User has used before from one somebody else claimed.
    field :token_hash, :binary, redact: true
    field :access_key, :binary, redact: true
    # How far back the first sync has come, so that it carries on from there
    field :history_from, :utc_datetime_usec
    # nil until the first sync has brought in all the history
    field :first_synced_at, :utc_datetime_usec
    # Why the last request failed: `Spending.SimpleFIN.accounts/3`
    field :problem, Ecto.Enum, values: [:unavailable, :refused, :unpaid]
    # What SimpleFIN itself reported: `t:Spending.SimpleFIN.error/0`, with text keys
    field :errors, {:array, :map}, default: []
    field :inserted_at, :utc_datetime_usec
    belongs_to :user, User
    has_many :accounts, Account, foreign_key: :simplefin_connection_id
    field :transaction_count, :integer, virtual: true
  end

  def put_access_key(%__MODULE__{id: id} = connection, %SimpleFIN.AccessKey{url: url}),
    do: %{connection | access_key: Encryption.encrypt(url, id)}

  @spec access_key(t) :: {:ok, SimpleFIN.AccessKey.t()} | :error
  def access_key(%__MODULE__{id: id, access_key: encrypted}) do
    with {:ok, url} <- Encryption.decrypt(encrypted, id),
         do: {:ok, %SimpleFIN.AccessKey{url: url}}
  end
end
