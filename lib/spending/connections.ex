defmodule Spending.Connections do
  @moduledoc """
  A User's SimpleFIN Connections. Nobody else can see or use them
  (`Spending.Access.connections/1`).
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Account,
    Clock,
    Connection,
    Jobs,
    Repo,
    SameAccounts,
    SimpleFIN,
    Sync,
    Transaction,
    Updates,
    User
  }

  @doc "The User's Connections, the oldest first, with their Accounts and how many Transactions came in."
  def list(user) do
    connections =
      user
      |> Access.connections()
      |> order_by([c], [c.inserted_at, c.id])
      |> preload(accounts: ^from(a in Account, order_by: [a.inserted_at, a.id]))
      |> Repo.all()

    counts =
      from(t in Transaction,
        join: a in assoc(t, :account),
        where: a.simplefin_connection_id in ^Enum.map(connections, & &1.id),
        where: is_nil(t.dropped_at),
        group_by: a.simplefin_connection_id,
        select: {a.simplefin_connection_id, count()}
      )
      |> Repo.all()
      |> Map.new()

    for connection <- connections,
        do:
          %{connection | transaction_count: Map.get(counts, connection.id, 0)}
          |> without_closed(connection.accounts)
  end

  # What SimpleFIN says about an Account that its User closed is no problem.
  defp without_closed(connection, accounts) do
    closed = for account <- accounts, account.closed, do: account.source_id
    %{connection | errors: Enum.reject(connection.errors, &(&1["account_id"] in closed))}
  end

  @doc """
  Trades the setup token a User pasted for a Connection, and starts its first
  sync. What can be wrong:

    * `:not_a_token` - it isn't one of SimpleFIN's; nothing was asked
    * `:used` - this User has connected with it before
    * `:refused` - SimpleFIN says it isn't there to claim: somebody else may have
    * `:unavailable` - SimpleFIN gave no proper answer
  """
  @spec connect(Spending.User.t(), String.t()) ::
          {:ok, Connection.t()} | {:error, :not_a_token | :used | :refused | :unavailable}
  def connect(user, text) do
    with {:ok, token} <- read_token(text),
         hash = :crypto.hash(:sha256, token.url),
         :ok <- unused(user, hash),
         {:ok, key} <- claim(token) do
      now = Clock.now()

      connection =
        %Connection{
          id: Ecto.UUID.generate(),
          user_id: user.id,
          token_hash: hash,
          next_sync_at: now,
          syncing: true,
          inserted_at: now
        }
        |> Connection.put_access_key(key)
        |> Repo.insert!()

      Jobs.insert(Sync.new(%{connection_id: connection.id}))
      changed(connection)
      {:ok, connection}
    end
  end

  @doc """
  Syncs one now. If today's requests are used up it doesn't, and `possible_at/1`
  says when it can.
  """
  def sync_now(user, id) do
    connection = Access.connection!(user, id)

    if possible_at(connection) == nil do
      # Due as well, for when jobs haven't started yet.
      connection =
        connection
        |> Ecto.Changeset.change(syncing: true, next_sync_at: Clock.now())
        |> Repo.update!()

      Jobs.insert(Sync.new(%{connection_id: connection.id}))
      changed(connection)
    end

    :ok
  end

  @doc """
  Ends one, and forgets its access key. Its Accounts stay, with all that is in them,
  and no longer update; a new Connection carries on in them (`Spending.SameAccounts`).
  """
  def disconnect!(user, id) do
    connection = Access.connection!(user, id)

    {:ok, _} =
      Repo.transact(fn ->
        SameAccounts.lock(user.id)

        from(u in User, where: u.id == ^user.id)
        |> Repo.update_all(push: [used_tokens: connection.token_hash])

        {:ok, Repo.delete!(connection, allow_stale: true)}
      end)

    changed(connection)
    :ok
  end

  @doc "When it can be synced again, or nil if it can be now."
  defdelegate possible_at(connection), to: Sync

  @doc "The User's Connection that feeds the Account, or nil if it has none or isn't theirs."
  def feeding(user, %{simplefin_connection_id: "" <> id} = account) do
    connection = user |> Access.connections() |> where([c], c.id == ^id) |> Repo.one()
    connection && without_closed(connection, [account])
  end

  def feeding(_user, _account), do: nil

  defp read_token(text),
    do: with(:error <- SimpleFIN.read_token(text), do: {:error, :not_a_token})

  defp unused(user, hash) do
    connected = user |> Access.connections() |> where([c], c.token_hash == ^hash)
    before = from u in User, where: u.id == ^user.id and ^hash in u.used_tokens

    if Repo.exists?(connected) or Repo.exists?(before),
      do: {:error, :used},
      else: :ok
  end

  defp claim(token),
    do: with({:error, :unknown} <- SimpleFIN.claim(token), do: {:error, :not_a_token})

  @doc "Tells the User's open pages."
  def changed(%Connection{user_id: user_id}), do: Updates.changed(user_id)
end
