defmodule Spending.Connection do
  @moduledoc """
  A SimpleFIN Connection. Get one through `Spending.Access` or
  `Spending.Connections`. Only `Spending.Sync` reads its access key.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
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
    # When it is synced next by itself, on Spending's own clock
    field :next_sync_at, :utc_datetime_usec
    # From the moment a sync is asked for until it ends
    field :syncing, :boolean, default: false
    # How many syncs in a row got no proper answer
    field :failures, :integer, default: 0
    # Every request of the last 24 hours, the newest first
    field :requested_at, {:array, :utc_datetime_usec}, default: []
    # Why the last request failed: `Spending.SimpleFIN.accounts/3`
    field :problem, Ecto.Enum, values: [:unavailable, :refused, :unpaid]
    # What the last sync reported: `t:Spending.SimpleFIN.error/0`, with text keys
    field :errors, {:array, :map}, default: []
    field :inserted_at, :utc_datetime_usec
    belongs_to :user, User
    has_many :accounts, Account, foreign_key: :simplefin_connection_id
    field :transaction_count, :integer, virtual: true
  end

  @doc """
  What Spending itself found wrong with an Account, or nil for another code. A sync stores
  it, for when the Account is gone; pages write it again, for whoever reads it.
  """
  def own_message("own.unsaved", name),
    do: gettext("Spending couldn't save what came for %{account}. It tries again.", account: name)

  def own_message("own.missing", name),
    do: gettext("The last answer had nothing about %{account}.", account: name)

  def own_message(_, _), do: nil

  @doc """
  Whether an error, with text keys, means that what came for the Account isn't
  everything. An unknown kind counts as the general one of its prefix.
  """
  def error_about?(%{"code" => "own." <> _} = error, account),
    do: error["account_id"] == account.source_id

  def error_about?(error, account) do
    cond do
      id = error["account_id"] -> id == account.source_id
      id = error["connection_id"] -> id == account.source_connection_id
      true -> true
    end
  end

  def put_access_key(%__MODULE__{id: id} = connection, %SimpleFIN.AccessKey{url: url}),
    do: %{connection | access_key: Encryption.encrypt(url, id)}

  @spec access_key(t) :: {:ok, SimpleFIN.AccessKey.t()} | :error
  def access_key(%__MODULE__{id: id, access_key: encrypted}) do
    with {:ok, url} <- Encryption.decrypt(encrypted, id),
         do: {:ok, %SimpleFIN.AccessKey{url: url}}
  end
end
