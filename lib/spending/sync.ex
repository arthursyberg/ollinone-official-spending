defmodule Spending.Sync do
  @moduledoc """
  Brings in what SimpleFIN has for one SimpleFIN Connection.

  The first sync walks back from now, a request at a time, until three in a row
  hold no settled Transaction or a year is reached. It keeps how far it came, so
  a stop or a failure makes it carry on from there.

  Each Account is saved by itself, and saving the same answer again changes
  nothing.
  """
  # A failed request counts toward SimpleFIN's daily limit, so tries lie apart.
  use Oban.Worker,
    queue: :sync,
    max_attempts: 20,
    unique: [period: :infinity, states: :incomplete]

  import Ecto.Query

  alias Spending.{
    Account,
    AccountGuess,
    Categorizing,
    Clock,
    Connection,
    Connections,
    Merchant,
    Repo,
    SimpleFIN,
    Transaction
  }

  @history_days 365
  @most_empty 3

  @doc "Jobs for the first syncs that haven't come to an end."
  def unfinished do
    from(c in Connection,
      where: is_nil(c.first_synced_at) and (is_nil(c.problem) or c.problem == :unavailable),
      select: c.id
    )
    |> Repo.all()
    |> Enum.map(&new(%{connection_id: &1}))
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"connection_id" => id}}) do
    case Repo.get(Connection, id) do
      %Connection{first_synced_at: nil} = connection ->
        case Connection.access_key(connection) do
          {:ok, key} -> walk_back(connection, key, 0)
          # The secret is another one than it was encrypted with.
          :error -> failed(connection, :refused)
        end

      _ ->
        :ok
    end
  end

  # After 1, 4, 16 and 64 minutes, then every 6 hours.
  @impl Oban.Worker
  def backoff(%Oban.Job{attempt: attempt}), do: min(60 * 4 ** min(attempt - 1, 5), 6 * 3600)

  defp walk_back(connection, key, empty) do
    # Banks' clocks and days differ, so it starts a day ahead.
    to = connection.history_from || DateTime.add(Clock.now(), 1, :day)
    oldest = DateTime.add(connection.inserted_at, -@history_days, :day)

    if empty == @most_empty or not DateTime.after?(to, oldest) do
      remember(connection, first_synced_at: Clock.now())
      :ok
    else
      from = Enum.max([DateTime.add(to, -SimpleFIN.most_days(), :day), oldest], DateTime)

      case SimpleFIN.accounts(key, from, to) do
        {:ok, answer} ->
          Enum.each(answer.accounts, &save(connection, &1))
          Categorizing.run(connection.user_id)
          errors = for error <- answer.errors, do: Map.new(error, fn {k, v} -> {"#{k}", v} end)
          errors = Enum.uniq(connection.errors ++ errors)
          connection = remember(connection, history_from: from, problem: nil, errors: errors)
          walk_back(connection, key, if(settled?(answer), do: 0, else: empty + 1))

        {:error, problem} ->
          failed(connection, problem)
      end
    end
  end

  defp settled?(answer),
    do: Enum.any?(answer.accounts, fn a -> Enum.any?(a.transactions, &(not &1.pending)) end)

  defp failed(connection, problem) do
    remember(connection, problem: problem)
    if problem == :unavailable, do: {:error, problem}, else: {:cancel, problem}
  end

  defp remember(connection, changes) do
    connection = connection |> Ecto.Changeset.change(changes) |> Repo.update!()
    Connections.changed(connection)
    connection
  end

  defp save(connection, source) do
    now = Clock.now()

    {:ok, _} =
      Repo.transaction(fn ->
        before = AccountGuess.before(connection, source)

        account =
          Repo.insert!(
            %Account{
              user_id: connection.user_id,
              simplefin_connection_id: connection.id,
              source_id: source.id,
              name: source.name,
              currency: source.currency,
              institution: source.institution,
              reported_balance: source.balance,
              balance_at: source.balance_at || now,
              inserted_at: now
            },
            on_conflict: {:replace, [:name, :institution, :reported_balance, :balance_at]},
            conflict_target: [:simplefin_connection_id, :source_id],
            returning: [:id]
          )

        for transactions <- Enum.chunk_every(source.transactions, 1000) do
          Repo.insert_all(Transaction, Enum.map(transactions, &row(&1, account.id, now)),
            on_conflict:
              {:replace,
               [:date, :amount, :description, :merchant, :pending, :posted_at, :transacted_at]},
            conflict_target: [:account_id, :source_id]
          )
        end

        AccountGuess.learn(account.id, before, source)
      end)
  end

  defp row(transaction, account_id, now) do
    %{
      id: Ecto.UUID.generate(),
      account_id: account_id,
      source_id: transaction.id,
      date: DateTime.to_date(transaction.transacted_at || transaction.posted_at || now),
      amount: transaction.amount,
      description: transaction.description,
      merchant: Merchant.name(transaction.payee || transaction.description),
      pending: transaction.pending,
      posted_at: transaction.posted_at,
      transacted_at: transaction.transacted_at,
      inserted_at: now
    }
  end
end
