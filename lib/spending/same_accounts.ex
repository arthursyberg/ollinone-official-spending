defmodule Spending.SameAccounts do
  @moduledoc """
  Keeps one SimpleFIN Account one, whichever SimpleFIN Connection it comes from and
  whatever id it has there, and keeps a deleted one away.

  By its id, `claim/3` recognises it before anything is saved. Under an id that is
  new, it is first saved apart, and `recognize/3` then makes it one with the earlier
  Account if `Spending.Recognizing` is sure, or else marks it To Review until its
  User says. The earlier one stays, with its id and all that its User did.

  Where two Connections have the same Account, the newest that works feeds it.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Account,
    Alerts,
    Balance,
    Budgets,
    Categories,
    Categorizing,
    Clock,
    Connection,
    Connections,
    Duplicates,
    FormerAccountId,
    Gaps,
    Goals,
    Hiding,
    Holding,
    Matching,
    Receipts,
    Recognizing,
    Recurring,
    Repo,
    Rule,
    SavedFilters,
    Sharing,
    Sync,
    Transaction,
    Transfers,
    Updates,
    User
  }

  @doc """
  Before `Spending.Sync` saves what came under that id, in the same database
  transaction. An Account that came under it before is this Connection's from now
  on. `:skip` says not to save it: it was deleted, or comes from a newer Connection.
  `here` are all ids in the answer, which are Accounts of their own.
  """
  @spec claim(Connection.t(), String.t(), MapSet.t()) :: :ok | :skip
  def claim(connection, source_id, here) do
    own = [simplefin_connection_id: connection.id, source_id: source_id]
    former = Repo.get_by(FormerAccountId, user_id: connection.user_id, source_id: source_id)

    cond do
      Repo.exists?(from a in Account, where: ^own) -> :ok
      former && former.account_id == nil -> :skip
      true -> claim_from(connection, source_id, here, former && former.account_id)
    end
  end

  defp claim_from(connection, source_id, here, former_id) do
    query =
      from a in Account,
        where: a.user_id == ^connection.user_id and not is_nil(a.source_id),
        order_by: [a.inserted_at, a.id],
        lock: "FOR UPDATE"

    accounts =
      if former_id,
        do: Repo.all(where(query, [a], a.source_id == ^source_id or a.id == ^former_id)),
        else: Repo.all(where(query, [a], a.source_id == ^source_id))

    case Enum.find(accounts, &takes_over?(connection, &1, here)) do
      nil when accounts == [] ->
        :ok

      nil ->
        :skip

      account ->
        if account.source_id != source_id, do: remember(account, account.source_id)

        account
        |> Ecto.Changeset.change(
          simplefin_connection_id: connection.id,
          source_id: source_id,
          source_connection_id: nil,
          closed: false
        )
        |> Repo.update!()

        :ok
    end
  end

  # Whether the Connection, or none, feeds the Account from now on.
  defp takes_over?(_, %{simplefin_connection_id: nil}, _), do: true
  defp takes_over?(nil, _, _), do: false

  defp takes_over?(%{id: id}, %{simplefin_connection_id: id} = account, here),
    do: account.source_id not in here

  # Whoever has it now, as the other Connection no longer does.
  defp takes_over?(_, %{closed: true}, _), do: true

  defp takes_over?(connection, account, _) do
    other = Repo.get!(Connection, account.simplefin_connection_id)

    other.problem == :refused or
      (connection.problem != :refused and
         DateTime.before?(other.inserted_at, connection.inserted_at))
  end

  defp remember(account, source_id) do
    Repo.insert_all(
      FormerAccountId,
      [%{user_id: account.user_id, source_id: source_id, account_id: account.id}],
      on_conflict: {:replace, [:account_id]},
      conflict_target: [:user_id, :source_id]
    )
  end

  @doc "Which of these ids `claim/3` keeps away from the Connection."
  def kept_away(connection, source_ids) do
    own =
      from a in Account,
        where: a.simplefin_connection_id == ^connection.id,
        select: a.source_id

    Repo.all(
      from f in FormerAccountId,
        where: f.user_id == ^connection.user_id and f.source_id in ^source_ids,
        where: f.source_id not in subquery(own),
        select: f.source_id
    )
  end

  @doc """
  Looks for earlier Accounts among those the Connection's answer brought for the
  first time. `here` are the ids in it, `errors` its errors, and `covers` is from
  when up to now everything has been asked for, or nil.
  """
  def recognize(connection, here, errors, covers) do
    accounts =
      Repo.all(
        from a in Account,
          where: a.user_id == ^connection.user_id and not is_nil(a.source_id),
          order_by: [a.inserted_at, a.id]
      )

    new = Enum.filter(accounts, &new?(&1, connection))
    others = Enum.reject(accounts, &(&1 in new or own?(&1, connection, here)))

    if new != [] do
      pairs =
        if others == [],
          do: %{same: [], may_be: []},
          else: Recognizing.pairs(with_transactions(new), with_transactions(others))

      for {id, earlier} <- pairs.same do
        complete = not Enum.any?(errors, &Connection.error_about?(&1, find(new, id)))
        {:ok, _} = join(connection.user_id, id, earlier, here, complete, covers)
      end

      joined = Enum.map(pairs.same, &elem(&1, 0))
      may_be = Enum.group_by(pairs.may_be, &elem(&1, 0), &elem(&1, 1))

      for account <- new,
          account.id not in joined,
          account.may_be != (may_be[account.id] || []) do
        # Unless its User said so meanwhile.
        from(a in Account,
          where: a.id == ^account.id and a.user_id == ^connection.user_id and not a.told_apart
        )
        |> Repo.update_all(set: [may_be: may_be[account.id] || []])
      end
    end

    :ok
  end

  # One that hasn't come in whole yet, or of which it is still asked.
  defp new?(account, connection) do
    first =
      connection.first_synced_at == nil and
        not DateTime.before?(account.inserted_at, connection.inserted_at)

    account.simplefin_connection_id == connection.id and not account.told_apart and
      (first or account.complete_until == nil or account.may_be != [])
  end

  defp own?(account, connection, here),
    do: account.simplefin_connection_id == connection.id and account.source_id in here

  defp find(accounts, id), do: Enum.find(accounts, &(&1.id == id))

  defp with_transactions(accounts) do
    transactions =
      from(t in Transaction,
        where: t.account_id in ^Enum.map(accounts, & &1.id),
        where: not t.pending and is_nil(t.dropped_at),
        select: {t.account_id, map(t, [:date, :amount, :description])}
      )
      |> Repo.all()
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))

    for account <- accounts, do: {account, transactions[account.id] || []}
  end

  @doc "The earlier Accounts that this one may be."
  def questions(_user, %{may_be: []}), do: []

  def questions(user, account) do
    user
    |> Access.accounts(:change)
    |> where([account: a], a.id in ^account.may_be)
    |> order_by([account: a], [a.inserted_at, a.id])
    |> Repo.all()
  end

  @doc "The User says that the Account is that earlier one. `{:error, :answered}` if that is no longer asked."
  def same(user, id, earlier_id) do
    account = Access.account!(user, id, :change)
    earlier = Access.account!(user, earlier_id, :change)

    joined =
      Hiding.telling(user.id, fn ->
        joined =
          join(user.id, account.id, earlier.id, MapSet.new(), true, ~U[1970-01-01 00:00:00Z])

        Categorizing.run(user.id)
        joined
      end)

    with {:ok, account} <- joined do
      tell(account)
      {:ok, account}
    end
  end

  @doc "The User says that the Account is none of the earlier ones."
  def apart(user, id) do
    user
    |> Access.account!(id, :change)
    |> Ecto.Changeset.change(told_apart: true, may_be: [])
    |> Repo.update!()
    |> tap(fn _ -> Updates.changed(user.id) end)
  end

  # Makes the two one. Who could see the earlier one still can; whoever only the new one
  # was shared with can't, as nobody chose to show them the history. `complete` and
  # `covers` are about what came for the new one, for `Spending.Matching`.
  defp join(user_id, id, earlier_id, here, complete, covers) do
    Repo.transact(fn ->
      lock(user_id)
      # Before any Transaction, as in `Spending.Categories.delete/3`.
      Categories.keep_all()
      account = Repo.get(Account, id)
      earlier = Repo.get(Account, earlier_id)

      if account && earlier && asked?(account, earlier, here) do
        viewers = Sharing.viewer_ids(account.id)
        first = join_transactions(account, earlier, complete, covers)
        {:ok, {become(account, earlier, here, first), viewers}}
      else
        {:error, :answered}
      end
    end)
    |> case do
      {:ok, {account, viewers}} ->
        Sharing.tell(viewers)
        {:ok, account}

      error ->
        error
    end
  end

  # A sync that is sure needn't have asked.
  defp asked?(account, earlier, here), do: MapSet.size(here) > 0 or earlier.id in account.may_be

  # The Transactions of the new one go through the same plan as an answer of the
  # bank's. Returns when the first settled one was posted.
  defp join_transactions(account, earlier, complete, covers) do
    came = transactions(account)
    known = Map.new(transactions(earlier), &{&1.source_id, &1})
    arrived = Enum.filter(came, &(&1.dropped_at == nil))

    # No two may have one id at the bank.
    for transaction <- came, stored = known[transaction.source_id] do
      Hiding.hide_alike([stored.id, transaction.id])

      if transaction.dropped_at,
        do: Repo.update_all(where(Transaction, id: ^transaction.id), set: [source_id: nil]),
        else: Duplicates.merge(stored.id, transaction.id)
    end

    stored = transactions(earlier)
    ids = Enum.map(stored, & &1.id)
    pairs = Repo.all(from d in Duplicates.there(), where: d.gone_id in ^ids)

    first =
      arrived
      |> Enum.reject(& &1.pending)
      |> Enum.map(& &1.posted_at)
      |> Enum.min(DateTime, fn -> nil end)

    since =
      earlier.complete_until && DateTime.add(earlier.complete_until, -Gaps.overlap_days(), :day)

    plan =
      Matching.plan(stored, pairs, arrived, %{
        complete: complete,
        latest: covers != nil and since != nil and not DateTime.after?(covers, since),
        expected: first && {first, DateTime.add(Clock.now(), 1, :day)},
        worked_on: Duplicates.worked_on(stored)
      })

    from(t in Transaction, where: t.account_id == ^account.id)
    |> Repo.update_all(set: [account_id: earlier.id])

    Transfers.forget_within(earlier.id)
    merge = plan.merge ++ for {gone, row} <- plan.replace, do: {gone, row.id}
    Sync.carry_out(%{plan | save: [], replace: [], merge: merge}, Clock.now())
    first
  end

  defp transactions(account),
    do: Repo.all(from t in Transaction, where: t.account_id == ^account.id, preload: :edit)

  defp become(account, earlier, here, first) do
    connection =
      account.simplefin_connection_id && Repo.get(Connection, account.simplefin_connection_id)

    feeds = takes_over?(connection, earlier, here)
    {kept, given_up} = if feeds, do: {account, earlier}, else: {earlier, account}

    from(f in FormerAccountId, where: f.account_id == ^account.id)
    |> Repo.update_all(set: [account_id: earlier.id])

    from(r in Rule, where: r.account_id == ^account.id)
    |> Repo.update_all(set: [account_id: earlier.id])

    SavedFilters.move(Account, account.id, earlier.id)

    Goals.move_account(account.id, earlier.id)
    Budgets.move_account(account.id, earlier.id)
    Recurring.move_account(account.id, earlier.id)
    Alerts.move(account.id, earlier.id)

    if feeds do
      Balance.move(account.id, earlier.id)
      Holding.move(account.id, earlier.id)
    end

    forget_question(account.id, account.user_id)
    Repo.delete!(account)

    if given_up.source_id != kept.source_id, do: remember(earlier, given_up.source_id)

    asked_at = account.inserted_at

    # Before anything came whole for the new one, the next sync goes on where the earlier
    # one is, and says what is missing. So it does after an answer that was only a part.
    goes_on = account.complete_until == nil or Gaps.partial?(earlier, first, asked_at)

    complete_until =
      if goes_on && earlier.complete_until,
        do: earlier.complete_until,
        else: latest(account.complete_until, earlier.complete_until)

    from_bank =
      if feeds,
        do: [
          simplefin_connection_id: account.simplefin_connection_id,
          source_id: account.source_id,
          source_connection_id: account.source_connection_id,
          closed: false,
          name: account.name,
          institution: account.institution,
          reported_balance: account.reported_balance,
          balance_at: account.balance_at,
          synced_at: latest(account.synced_at, earlier.synced_at),
          complete_until: complete_until
        ],
        else: []

    chosen =
      for field <- [
            :chosen_name,
            :chosen_kind,
            :chosen_owed_as,
            :group,
            :interest_rate,
            :monthly_payment
          ],
          do: {field, Map.get(earlier, field) || Map.get(account, field)}

    gaps =
      if feeds and not goes_on,
        do: Gaps.after_reconnecting(earlier, first, asked_at, Clock.now()),
        else: earlier.gaps

    joined =
      earlier
      |> Ecto.Changeset.change(from_bank ++ chosen)
      |> Ecto.Changeset.put_embed(:gaps, gaps)
      |> Repo.update!()

    # Two of one Connection are never the same.
    if joined.simplefin_connection_id do
      from(a in Account, where: a.simplefin_connection_id == ^joined.simplefin_connection_id)
      |> forget_among(joined.id)
    end

    joined
  end

  defp latest(a, b), do: [a, b] |> Enum.reject(&is_nil/1) |> Enum.max(DateTime, fn -> nil end)

  defp forget_question(id, user_id),
    do: from(a in Account, where: a.user_id == ^user_id) |> forget_among(id)

  defp forget_among(accounts, id) do
    from(a in accounts, where: ^id in a.may_be) |> Repo.update_all(pull: [may_be: id])
  end

  @doc "Deletes an Account and all that is in it, for everyone. No sync brings it back."
  def delete!(user, id) do
    {:ok, {account, viewers}} =
      Repo.transact(fn ->
        account = Access.account!(user, id, :change)
        lock(account.user_id)
        # As it is after a sync that was saving it.
        account = Access.account!(user, account.id, :change)
        forget_question(account.id, account.user_id)
        if account.source_id, do: remember(account, account.source_id)
        viewers = Sharing.viewer_ids(account.id)
        # Which leaves its former ids without an Account.
        Repo.delete!(account)
        {:ok, {account, viewers}}
      end)

    Receipts.clean_up()
    # Without it, another may be the only other side of a Transfer that fits.
    Categorizing.run(account.user_id)

    if connection = fed_by(account) do
      errors = Enum.reject(connection.errors, &(&1["account_id"] == account.source_id))

      from(c in Connection, where: c.id == ^connection.id)
      |> Repo.update_all(set: [errors: errors])
    end

    tell(account)
    Sharing.tell(viewers)
    :ok
  end

  defp fed_by(%{simplefin_connection_id: nil}), do: nil
  defp fed_by(account), do: Repo.get(Connection, account.simplefin_connection_id)

  defp tell(account), do: if(connection = fed_by(account), do: Connections.changed(connection))

  @doc "No sync of the User saves anything until the running database transaction ends."
  def lock(user_id),
    do:
      Repo.one!(from u in User, where: u.id == ^user_id, select: u.id, lock: "FOR NO KEY UPDATE")
end
