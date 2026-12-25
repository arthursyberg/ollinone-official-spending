defmodule Spending.Accounts do
  @moduledoc "A User's Accounts and the Transactions in them. Who may do what is up to `Spending.Access`."
  import Ecto.Query
  alias Spending.{Access, Account, Clock, Edits, Repo, Transaction}

  @doc "Every Account the User can see, the oldest first, so that each keeps its place."
  def list(user) do
    user
    |> Access.accounts()
    |> order_by([a], [a.inserted_at, a.id])
    |> Repo.all()
    |> with_balances()
  end

  @doc "One Account with its balance."
  def get!(user, id) do
    [account] = with_balances([Access.account!(user, id, :see)])
    account
  end

  @doc "A changeset for a new Manual Account."
  def change_new(params \\ %{}), do: Account.manual_changeset(%Account{}, params)

  @doc "Adds a Manual Account."
  def create(user, params) do
    %Account{user_id: user.id, inserted_at: Clock.now()}
    |> Account.manual_changeset(params)
    |> Repo.insert()
  end

  # What the bank reported, or else what its Transactions come to. It is what is
  # really in each, whatever part of its Transactions a User may see.
  defp with_balances(accounts) do
    sums =
      from(t in Transaction,
        where: t.account_id in ^Enum.map(accounts, & &1.id),
        join: a in assoc(t, :account),
        group_by: a.id,
        select: {a.id, a.starting_balance + sum(t.amount)}
      )
      |> Repo.all()
      |> Map.new()

    for account <- accounts,
        do: %{
          account
          | balance:
              account.reported_balance || Map.get(sums, account.id, account.starting_balance)
        }
  end

  @doc """
  The newest `limit` Transactions the User can see, and whether there are more.
  `account:` takes only those in one Account.
  """
  def list_transactions(user, limit, opts \\ []) do
    query =
      user
      |> Access.transactions()
      |> order_by([transaction: t], desc: t.date, desc: t.inserted_at, desc: t.id)
      |> limit(^(limit + 1))

    query =
      if account = opts[:account],
        do: where(query, [transaction: t], t.account_id == ^account.id),
        else: query

    transactions = Repo.all(query)
    {Enum.take(transactions, limit), length(transactions) > limit}
  end

  @doc "A Transaction to fill in and give to `save_transaction/3`."
  def new_transaction!(user, account_id, date) do
    account = by_hand!(Access.account!(user, account_id, :change))
    %Transaction{account_id: account.id, account: account, edit: nil, date: date}
  end

  def change_transaction(transaction, params \\ %{}),
    do: Transaction.manual_changeset(transaction, params)

  @doc "Adds the Transaction, or changes the one that is there."
  def save_transaction(user, %Transaction{} = transaction, params) do
    if transaction.id do
      Edits.record(user, [transaction.id], fn [transaction] ->
        by_hand!(transaction.account)
        transaction |> Transaction.manual_changeset(params) |> Repo.update()
      end)
    else
      account = by_hand!(Access.account!(user, transaction.account_id, :change))

      %{transaction | account: account, inserted_at: Clock.now()}
      |> Transaction.manual_changeset(params)
      |> Repo.insert()
    end
  end

  def delete_transaction!(user, id),
    do: user |> transaction_by_hand!(id) |> Repo.delete!(allow_stale: true)

  # What a bank sent stays as it is.
  defp by_hand!(account),
    do: if(Account.manual?(account), do: account, else: raise(Access.Forbidden))

  defp transaction_by_hand!(user, id) do
    transaction = Access.transaction!(user, id, :change)
    by_hand!(transaction.account)
    transaction
  end
end
