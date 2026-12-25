defmodule Spending.UserDeletion do
  @moduledoc """
  Erases a User whom the Hub deleted, and all that is theirs.

  Everything that belongs to them goes with their row, by the foreign keys: **a new table
  of a User's data needs one that leads to `users` with `on_delete: :delete_all`**.

  Only an Account that they shared stays, for those they shared it with, without a User:
  it is frozen (`Spending.Account.frozen?/1`). It keeps what those could see, and nothing
  else. `freeze/1` takes out the rest: what was Hidden or dropped, what is guessed or was
  chosen behind what is shown, the bank's own names and ids, balances over time, holdings,
  and what was said about bills, as none is expected there any more. Receipts go too, as
  all of a Deleted User's do. What is new on an Account or a Transaction and not for those
  viewers must be taken out there.

  What they see doesn't change by it. Totals never had what was Hidden in them. A balance
  always had, and keeps it, or it would jump by just that amount: a bank's is what it last
  reported, and a Manual Account's starting balance takes over what is taken out.

  `SpendingWeb.FullLifeCase` in the tests finds whatever is forgotten here by itself.
  """
  import Ecto.Query

  alias Spending.{
    Account,
    Balance,
    BudgetAccount,
    BudgetShare,
    Categories,
    Holding,
    PossibleDuplicate,
    Receipt,
    Receipts,
    RecurringChoice,
    Repo,
    Share,
    Sharing,
    Transaction,
    User
  }

  # Ten years of Transactions take about ten seconds on a fast computer. On a slow one the Hub
  # may stop waiting, but this goes on, so that a later Notice finds it done.
  @opts [timeout: 600_000]

  @doc """
  Erases the User with that `sub`. `:ok` says that nothing is left, also if they were
  erased before or never known; `:error` that a file is, and to try again.
  """
  @spec erase(sub :: String.t()) :: :ok | :error
  def erase(sub) do
    {:ok, told} = Repo.transact(fn -> {:ok, erase_rows(sub)} end, @opts)
    # Their own open pages end, and those of others load again without what is gone.
    Sharing.tell(told)
    # Also if they were gone already, as the files may not have been.
    Receipts.clean_up()
  end

  # Returns whose open pages may show something that is gone.
  defp erase_rows(sub) do
    # One at a time, as two may have shared with each other.
    query!("SELECT pg_advisory_xact_lock(hashtextextended('user_deletion', 0))", [])

    # Waits for a sync that is saving, and for a change of theirs. The next ones find
    # nobody, and save nothing.
    user = Repo.one(from(u in User, where: u.sub == ^sub, lock: "FOR UPDATE"), @opts)

    if user do
      # Before any Transaction, as in `Spending.Categories.delete/3`.
      Categories.keep_all()
      told = related(user.id)

      # Nobody can begin or end sharing one of these until this is done.
      accounts =
        Repo.all(
          from(a in Account,
            where: a.user_id == ^user.id or a.id in subquery(shared_with(user.id)),
            order_by: a.id,
            lock: "FOR UPDATE",
            select: {a.id, a.user_id}
          ),
          @opts
        )

      Repo.delete_all(from s in Share, where: s.user_id == ^user.id)
      ids = for {id, _} <- accounts, do: id
      shared = Repo.all(from s in Share, where: s.account_id in ^ids, select: s.account_id)

      forget_receipts(user.id)
      freeze(for {id, owner} <- accounts, owner == user.id, id in shared, do: id)
      # The last one that a frozen one was shared with is gone.
      Repo.delete_all(
        from(a in Account, where: a.id in ^(ids -- shared) and is_nil(a.user_id)),
        @opts
      )

      forget_elsewhere(user.id)
      Repo.delete!(user, @opts)
      told
    else
      []
    end
  end

  defp shared_with(id), do: from(s in Share, where: s.user_id == ^id, select: s.account_id)

  # The User, and everybody that they shared something with, or who did with them
  defp related(id) do
    accounts =
      from s in Share,
        join: a in Account,
        on: a.id == s.account_id,
        where: a.user_id == ^id or s.user_id == ^id,
        select: [a.user_id, s.user_id]

    budgets =
      from s in BudgetShare,
        join: b in assoc(s, :budget),
        where: b.user_id == ^id or s.user_id == ^id,
        select: [b.user_id, s.user_id]

    # Whom others show what a Budget comes to over an Account of theirs
    covered =
      from s in BudgetShare,
        join: c in BudgetAccount,
        on: c.budget_id == s.budget_id,
        join: a in Account,
        on: a.id == c.account_id,
        where: a.user_id == ^id,
        select: s.user_id

    [id, Repo.all(accounts), Repo.all(budgets), Repo.all(covered)]
    |> List.flatten()
    |> Enum.reject(&is_nil/1)
    |> Enum.uniq()
  end

  defp forget_receipts(user_id) do
    theirs =
      from t in Transaction,
        join: a in assoc(t, :account),
        where: a.user_id == ^user_id,
        select: t.id

    Repo.delete_all(from(r in Receipt, where: r.transaction_id in subquery(theirs)), @opts)
  end

  # What has their ids without a foreign key
  defp forget_elsewhere(user_id) do
    query!(
      """
      DELETE FROM alerts WHERE split_part(subject, ':', 1) IN (
        SELECT id::text FROM budgets WHERE user_id = $1
        UNION ALL SELECT id::text FROM accounts WHERE user_id = $1
      )
      """,
      [uuid(user_id)]
    )

    # Also those that are done, which Oban keeps for a day.
    query!(
      """
      DELETE FROM oban_jobs WHERE args ->> 'user_id' = $1::uuid::text
        OR args ->> 'connection_id' IN (SELECT id::text FROM simplefin_connections WHERE user_id = $1)
      """,
      [uuid(user_id)]
    )
  end

  defp freeze([]), do: :ok

  defp freeze(ids) do
    uuids = Enum.map(ids, &uuid/1)

    # Before anything goes, as what is Hidden, and which splits count, hangs on the rest.
    %{rows: rows} =
      query!(
        """
        SELECT id FROM transactions WHERE account_id = ANY ($1)
          AND (dropped_at IS NOT NULL OR id IN (SELECT transaction_id FROM hidden_transactions))
        """,
        [uuids]
      )

    kept_back = List.flatten(rows)

    query!(
      """
      DELETE FROM splits_by_rule s USING transactions t
      WHERE t.id = s.transaction_id AND t.account_id = ANY ($1)
        AND NOT EXISTS (SELECT FROM counted_splits c WHERE c.id = s.id)
      """,
      [uuids]
    )

    # Each has what is shown as what was guessed, so that no choice is left to see. A link
    # to one that goes is emptied by its foreign key.
    query!(
      """
      UPDATE transactions t SET
        description = COALESCE(e.merchant, t.merchant_by_rule, t.merchant, t.description),
        merchant = NULL, merchant_by_rule = NULL, guessed_from = NULL, ruled_from = NULL,
        tags_by_rule = CASE WHEN e.tags IS NULL THEN t.tags_by_rule END,
        guessed_category_id = COALESCE(e.category_id, t.guessed_category_id,
          (SELECT id FROM categories WHERE key = 'other')),
        category_unsure = false, category_by_rule = false,
        guessed_refund_of_id = r.purchase_id,
        guessed_transfer_to_id = CASE WHEN t.amount < 0 THEN x.other_id END,
        source_id = NULL, posted_at = NULL, transacted_at = NULL
      FROM transactions same
      LEFT JOIN transaction_edits e ON e.transaction_id = same.id
      LEFT JOIN refunds r ON r.refund_id = same.id
      LEFT JOIN transfers x ON x.transaction_id = same.id
      WHERE same.id = t.id AND t.account_id = ANY ($1) AND t.id <> ALL ($2)
      """,
      [uuids, kept_back]
    )

    query!(
      """
      UPDATE transaction_edits e SET
        merchant = NULL, category_at = NULL, refund_chosen = false, refund_of_id = NULL,
        no_transfer = false, transfer_to_id = NULL
      FROM transactions t WHERE t.id = e.transaction_id AND t.account_id = ANY ($1)
      """,
      [uuids]
    )

    query!(
      """
      UPDATE accounts a SET starting_balance = starting_balance + gone.amount
      FROM (
        SELECT account_id, sum(amount) AS amount FROM transactions WHERE id = ANY ($1) GROUP BY 1
      ) gone
      WHERE a.id = gone.account_id AND a.reported_balance IS NULL
      """,
      [kept_back]
    )

    # Others may have been told of one before it was Hidden.
    query!(
      "DELETE FROM alerts WHERE subject = ANY ($1::uuid[]::text[]) OR transaction_ids && $1::uuid[]",
      [kept_back]
    )

    query!("DELETE FROM transactions WHERE id = ANY ($1)", [kept_back])

    for table <- [Balance, Holding, RecurringChoice],
        do: Repo.delete_all(from(x in table, where: x.account_id in ^ids), @opts)

    theirs = from t in Transaction, where: t.account_id in ^ids, select: t.id

    Repo.delete_all(
      from(d in PossibleDuplicate,
        where: d.gone_id in subquery(theirs) or d.came_id in subquery(theirs)
      ),
      @opts
    )

    # Of SimpleFIN's id, only that there was one stays: it says that a bank kept it.
    query!(
      """
      UPDATE accounts SET user_id = NULL, simplefin_connection_id = NULL,
        source_id = CASE WHEN source_id IS NOT NULL THEN '' END, source_connection_id = NULL,
        name = COALESCE(chosen_name, name), chosen_name = NULL,
        guessed_kind = COALESCE(chosen_kind, guessed_kind), chosen_kind = NULL, kind_unsure = false,
        "group" = NULL, interest_rate = NULL, monthly_payment = NULL, may_be = '{}', told_apart = false,
        complete_until = NULL, closed = false
      WHERE id = ANY ($1)
      """,
      [uuids]
    )

    :ok
  end

  defp query!(sql, params), do: Repo.query!(sql, params, @opts)
  defp uuid(id), do: Ecto.UUID.dump!(id)
end
