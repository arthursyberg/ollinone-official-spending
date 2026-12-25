defmodule Spending.Accounts do
  @moduledoc "A User's Accounts and the Transactions in them. Who may do what is up to `Spending.Access`."
  import Ecto.Query
  import Spending.Find, only: [called: 2]

  alias Spending.{
    Access,
    Account,
    Categorizing,
    Clock,
    Edits,
    Hiding,
    Receipts,
    Repo,
    Totals,
    Transaction,
    Updates,
    User
  }

  @doc "Every Account the User can see, the oldest first, so that each keeps its place."
  def list(user) do
    user
    |> Access.accounts()
    |> order_by([a], [a.inserted_at, a.id])
    |> Repo.all()
    |> with_balances()
  end

  @doc "Those that are their own."
  def list_own(user), do: user |> list() |> Enum.reject(& &1.shared_by)

  @doc "One Account with its balance."
  def get!(user, id) do
    [account] = with_balances([Access.account!(user, id, :see)])
    account
  end

  @doc "A changeset for a new Manual Account."
  def change_new(params \\ %{}),
    do: Account.manual_changeset(%Account{chosen_kind: :other}, params)

  @doc "Adds a Manual Account."
  def create(user, params) do
    %Account{user_id: user.id, chosen_kind: :other, inserted_at: Clock.now()}
    |> Account.manual_changeset(params)
    |> Repo.insert()
    |> tap(fn _ -> Updates.changed(user.id) end)
  end

  @doc "A changeset for what the User chooses for an Account: its name, kind and group."
  def change_choices(account, params \\ %{}), do: Account.choices_changeset(account, params)

  @doc "Keeps what the User chose, which no sync undoes."
  def save_choices(user, id, params) do
    user
    |> Access.account!(id, :change)
    |> Account.choices_changeset(params)
    |> Repo.update()
    |> tap(fn _ -> Updates.changed(user.id) end)
  end

  @doc """
  The User says whether `account`'s balance, as they saw it, is owed. Only for a
  SimpleFIN Account: in a Manual one, they typed the sign.
  """
  def save_owed!(user, account, owed) do
    if Account.manual?(account), do: raise(Access.Forbidden)

    user
    |> Access.account!(account.id, :change)
    |> Ecto.Changeset.change(chosen_owed_as: Account.owed_as(account, owed))
    |> Repo.update!()
    |> tap(fn _ -> Updates.changed(user.id) end)
  end

  @doc "The User says whether they closed it at the bank, so that nothing is expected of SimpleFIN."
  def save_closed!(user, id, closed) do
    account = Access.account!(user, id, :change)
    if Account.manual?(account), do: raise(Access.Forbidden)

    account
    |> Ecto.Changeset.change(closed: closed)
    |> Repo.update!()
    |> tap(fn _ -> Updates.changed(user.id) end)
  end

  @doc "The names of the User's groups."
  def groups(user) do
    from([account: a] in Access.accounts(user, :change),
      where: not is_nil(a.group),
      distinct: true,
      order_by: a.group,
      select: a.group
    )
    |> Repo.all()
  end

  # What the bank reported, or else what its Transactions come to. It is what is
  # really in each, whatever part of its Transactions a User may see.
  defp with_balances(accounts) do
    sums =
      from(t in Transaction,
        where: t.account_id in ^Enum.map(accounts, & &1.id) and is_nil(t.dropped_at),
        join: a in assoc(t, :account),
        group_by: a.id,
        select: {a.id, a.starting_balance + sum(t.amount)}
      )
      |> Repo.all()
      |> Map.new()

    for account <- accounts do
      balance =
        if account.reported_balance,
          do: Account.bank_balance(account),
          else: Map.get(sums, account.id, account.starting_balance)

      %{account | balance: balance}
    end
  end

  @doc """
  The newest `limit` Transactions the User can see, and whether there are more.
  `account:` takes only those in one Account, `ids:` only those of these ids, and
  `selection:` those that `Spending.Totals` adds up for it.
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

    query = if ids = opts[:ids], do: where(query, [transaction: t], t.id in ^ids), else: query

    query =
      if selection = opts[:selection], do: Totals.only(query, user, selection), else: query

    transactions = Repo.all(query)
    {Enum.take(transactions, limit), length(transactions) > limit}
  end

  @doc "How many Transactions are To Review."
  def count_to_review(user) do
    user
    |> Access.transactions()
    |> exclude(:preload)
    |> Totals.only(user, %{to_review: true, accounts: :seen})
    |> Repo.aggregate(:count)
  end

  @doc "Every tag on a Transaction that the User can see."
  def tags(user) do
    each =
      from [transaction: t, edit: e] in exclude(Access.transactions(user), :preload),
        select: %{tag: fragment("unnest(COALESCE(?, ?))", e.tags, t.tags_by_rule)}

    from(t in subquery(each), distinct: true, order_by: t.tag, select: t.tag) |> Repo.all()
  end

  @doc "Every merchant of a Transaction that the User can see, with `selection:` only of those."
  def merchants(user, opts \\ []) do
    query = exclude(Access.transactions(user), :preload)
    query = if selection = opts[:selection], do: Totals.only(query, user, selection), else: query

    each = from [transaction: t, edit: e] in query, select: %{name: called(t, e)}

    from(t in subquery(each),
      group_by: fragment("lower(?)", t.name),
      order_by: fragment("lower(?)", t.name),
      select: min(t.name)
    )
    |> Repo.all()
  end

  @doc """
  The Transactions that `Spending.Totals` adds up for a selection, or all that the User
  can see without one, the newest first, a few hundred at a time. Which they are is
  decided at once, but each lot is only read when it is needed.
  """
  @spec stream_transactions(User.t(), Totals.selection() | nil) :: Enumerable.t()
  def stream_transactions(user, selection) do
    query = exclude(Access.transactions(user), :preload)
    query = if selection, do: Totals.only(query, user, selection), else: query

    from([transaction: t] in query,
      order_by: [desc: t.date, desc: t.inserted_at, desc: t.id],
      select: t.id
    )
    |> Repo.all()
    |> Stream.chunk_every(500)
    |> Stream.map(fn ids ->
      found =
        user
        |> Access.transactions()
        |> where([transaction: t], t.id in ^ids)
        |> Repo.all()
        |> Map.new(&{&1.id, &1})

      # One may be gone, or Hidden, by now.
      for id <- ids, transaction = found[id], do: transaction
    end)
  end

  @doc "A Transaction to fill in and give to `save_transaction/3`."
  def new_transaction!(user, account_id, date) do
    account = by_hand!(Access.account!(user, account_id, :change))

    %Transaction{
      account_id: account.id,
      account: account,
      edit: nil,
      guessed_category: nil,
      parts: [],
      refund: nil,
      transfer: nil,
      hiding: nil,
      splits_by_rule: [],
      may_have_become: [],
      may_have_been: [],
      date: date
    }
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
      now = Clock.now()

      Hiding.telling(user.id, now, fn ->
        %{transaction | account: account, inserted_at: now}
        |> Transaction.manual_changeset(params)
        |> Repo.insert()
        |> tap(fn _ -> Categorizing.run(user.id) end)
      end)
    end
  end

  def delete_transaction!(user, id),
    do:
      user
      |> transaction_by_hand!(id)
      |> Repo.delete!(allow_stale: true)
      # Without it, another may be the only one that fits.
      |> tap(fn _ -> Categorizing.run(user.id) end)
      |> tap(fn _ -> Receipts.clean_up() end)

  # What a bank sent stays as it is.
  defp by_hand!(account),
    do: if(Account.manual?(account), do: account, else: raise(Access.Forbidden))

  defp transaction_by_hand!(user, id) do
    transaction = Access.transaction!(user, id, :change)
    by_hand!(transaction.account)
    transaction
  end
end
