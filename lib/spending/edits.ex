defmodule Spending.Edits do
  @moduledoc """
  What a User changes about their Transactions, one or many at once, and undoing
  the last of it.

  Everything that changes a Transaction for a User goes through `record/3`, which
  keeps how each one was in `Spending.LastChange`. A new kind of change needs
  only its place in `state/3` and `restore/1`, and one that points at a Category
  also in `move_category/2`. One that is added or deleted by hand goes through `add/2` and
  `delete/2`: a deleted one is dropped, and really goes once that can't be undone.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset, except: [change: 1, change: 2]
  import Ecto.Query
  require Spending.Find

  alias Spending.{
    Access,
    Account,
    Categorizing,
    Category,
    Clock,
    Duplicates,
    Find,
    GuessedLinks,
    Hiding,
    LastChange,
    Receipts,
    Repo,
    Rules,
    Split,
    Transaction,
    TransactionEdit,
    UserLock
  }

  @edited [
    :category_id,
    :category_at,
    :merchant,
    :note,
    :tags,
    :splits_chosen,
    :refund_chosen,
    :refund_of_id,
    :no_transfer,
    :transfer_to_id,
    :hidden
  ]
  # What a User types for one in a Manual Account
  @typed [:date, :amount, :description]
  # PostgreSQL takes 65,535 values at a time.
  @chunk 5000

  # One

  @doc "A changeset for what a User can change about one from a bank."
  def change(transaction, params \\ %{}) do
    (transaction.edit || %TransactionEdit{transaction_id: transaction.id})
    |> TransactionEdit.bank_changeset(transaction, params)
  end

  @doc "How many of the User's Transactions are called that."
  def count_named(user, name), do: user |> named(name) |> Repo.aggregate(:count)

  defp named(user, name) do
    user
    |> Access.transactions(:change)
    |> exclude(:preload)
    |> where(
      [transaction: t, edit: e],
      Find.called(t, e) == ^name
    )
  end

  @doc "Saves `change/2`. Its name goes to all that have the same one now, if `all` says so."
  def save(user, id, params) do
    transaction = Access.transaction!(user, id, :change)

    others =
      if transaction |> change(params) |> get_field(:all),
        do: user |> named(Transaction.name(transaction)) |> select([t], t.id) |> Repo.all(),
        else: []

    named = [transaction.id | others]
    # What may be the same purchase is hidden with it.
    {same, dropped} = Hiding.maybe_same(transaction.id)

    record(user, Enum.uniq(named ++ same), fn transactions ->
      changeset = transactions |> Enum.find(&(&1.id == transaction.id)) |> change(params)

      with {:ok, _} <- Repo.insert_or_update(changeset) do
        with {:ok, name} <- fetch_change(changeset, :name),
             do: transactions |> Enum.filter(&(&1.id in named)) |> rename(name)

        if fetch_change(changeset, :hidden) == {:ok, true},
          do: Hiding.hide(same ++ dropped)

        {:ok, transaction.id}
      end
    end)
  end

  # Many

  @many %{category_id: :string, name: :string, add_tags: :string, remove_tags: :string}

  @doc """
  A changeset for what a User can change about many at once. What is left empty
  stays as it is; the `category_id` `"none"` takes the User's choice away.
  """
  def change_many(params \\ %{}) do
    {%{}, @many}
    |> cast(params, Map.keys(@many))
    |> TransactionEdit.validate_name(:name)
    |> TransactionEdit.validate_tags(:add_tags)
    |> TransactionEdit.validate_tags(:remove_tags)
  end

  @doc "Changes them all, or none, and returns how many."
  def save_many(user, ids, params) do
    changeset = change_many(params)

    changeset =
      if changeset.changes == %{} and changeset.valid?,
        do: add_error(changeset, :category_id, gettext("Choose what to change")),
        else: changeset

    with {:ok, changes} <- apply_action(changeset, :update) do
      record(user, ids, fn transactions ->
        with :ok <- put_category(transactions, changes[:category_id]) do
          if name = changes[:name], do: rename(transactions, name)
          put_tags(transactions, changes)
          {:ok, length(transactions)}
        else
          :error ->
            changeset
            |> add_error(:category_id, gettext("Choose one from the list"))
            |> apply_action(:update)
        end
      end)
    end
  end

  defp put_category(_transactions, nil), do: :ok

  defp put_category(transactions, "none"),
    do: choose(transactions, fn _ -> nil end)

  defp put_category(transactions, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         [_] <- keep_categories([id]),
         do: choose(transactions, fn _ -> id end),
         else: (_ -> :error)
  end

  # One that has it already was chosen when it was.
  defp choose(transactions, fun) do
    transactions
    |> Enum.map(&{&1, fun.(&1)})
    |> Enum.reject(fn {%{edit: edit}, id} -> id == (edit && edit.category_id) end)
    |> Enum.map(fn {%{id: transaction_id}, id} ->
      %{
        transaction_id: transaction_id,
        category_id: id,
        category_at: TransactionEdit.category_at(id)
      }
    end)
    |> write_edits([:category_id, :category_at])
  end

  @doc "The User says that the guessed Categories of these are right. Returns how many were To Review."
  def confirm(user, ids) do
    record(user, ids, fn transactions ->
      unsure = Enum.filter(transactions, &(:category in Transaction.to_review(&1)))
      # One that is being deleted gives its place to another, which they didn't see.
      there = unsure |> Enum.map(& &1.guessed_category_id) |> Enum.uniq() |> keep_categories()
      unsure = Enum.filter(unsure, &(&1.guessed_category_id in there))
      choose(unsure, & &1.guessed_category_id)
      {:ok, length(unsure)}
    end)
  end

  defp put_tags(transactions, changes) do
    add = TransactionEdit.read_tags(changes[:add_tags])
    remove = TransactionEdit.read_tags(changes[:remove_tags])

    if add != [] or remove != [] do
      put(transactions, :tags, fn transaction ->
        tags = TransactionEdit.remove_tags(Transaction.tags(transaction), remove)
        TransactionEdit.add_tags(add, tags)
      end)
    end
  end

  # An empty name brings the Rule's or the bank's back.
  defp rename(transactions, name) do
    {by_hand, from_bank} = Enum.split_with(transactions, &Account.manual?(&1.account))

    if name do
      ids = Enum.map(by_hand, & &1.id)
      Repo.update_all(from(t in Transaction, where: t.id in ^ids), set: [description: name])
    end

    put(from_bank, :merchant, &if(name != Transaction.default_name(&1), do: name))
  end

  # Sets one field of each one's edit, and leaves the others.
  defp put(transactions, field, fun) do
    transactions
    |> Enum.map(&%{:transaction_id => &1.id, field => fun.(&1)})
    |> write_edits([field])
  end

  defp write_edits(rows, fields) do
    for rows <- Enum.chunk_every(rows, @chunk) do
      Repo.insert_all(TransactionEdit, rows,
        on_conflict: {:replace, fields},
        conflict_target: :transaction_id
      )
    end

    :ok
  end

  # The last change

  @doc """
  Runs `change` on the User's Transactions with those ids, in one database
  transaction, and keeps how they were for `undo/1`. It returns `{:ok, result}`,
  or `{:error, reason}` to change nothing. One that leaves all as it was isn't
  the last change.
  """
  def record(user, ids, change), do: record(user, fn -> {:ok, ids, change} end)

  @doc "As `record/3`, for when only `prepare`, in the same database transaction, can say which ones and what."
  def record(user, prepare) do
    fn ->
      UserLock.hold!(user.id)

      with {:ok, ids, change} <- prepare.(),
           transactions = Access.transactions!(user, ids, :change),
           before = states(transactions),
           was = chosen(ids),
           {:ok, result} <- change.(transactions) do
        now = states(Access.transactions!(user, ids, :change))

        changed =
          for {id, before} <- before,
              before != now[id],
              do: %{user_id: user.id, transaction_id: id, before: changed(before, now[id])}

        if changed != [], do: keep(user, changed)

        Categorizing.forget(
          user.id,
          for(%{before: %{edit: %{hidden: _}}} = c <- changed, do: c.transaction_id)
        )

        corrected(user, was, chosen(ids))

        {:ok, result}
      end
    end
    |> then(&Hiding.telling(user.id, fn -> finish(user, Repo.transact(&1)) end))
  end

  defp corrected(user, before, now) do
    were = for {id, was} <- before, was != now[id], into: %{}, do: {id, was}
    Categorizing.corrected(user.id, were)
  end

  # The Categories their User chose, by Transaction
  defp chosen(ids) do
    from(t in Transaction,
      left_join: e in assoc(t, :edit),
      where: t.id in ^ids,
      select: {t.id, e.category_id}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Runs `insert`, which adds one Transaction of the User's at that time, as their last change."
  def add(user, at, insert) do
    fn ->
      UserLock.hold!(user.id)

      with {:ok, transaction} <- insert.() do
        keep(user, [
          %{user_id: user.id, transaction_id: transaction.id, before: %{added: true}}
        ])

        corrected(user, %{transaction.id => nil}, chosen([transaction.id]))

        {:ok, transaction}
      end
    end
    |> then(&Hiding.telling(user.id, at, fn -> finish(user, Repo.transact(&1)) end))
  end

  @doc "Deletes one of the User's, as their last change."
  def delete(user, id) do
    fn ->
      UserLock.hold!(user.id)
      query = from t in Transaction, where: t.id == ^id and is_nil(t.dropped_at)
      {count, _} = Repo.update_all(query, set: [dropped_at: Clock.now()])

      if count == 1,
        do: keep(user, [%{user_id: user.id, transaction_id: id, before: %{deleted: true}}])

      {:ok, count}
    end
    |> then(&Hiding.telling(user.id, fn -> finish(user, Repo.transact(&1)) end))
  end

  defp keep(user, changed) do
    forget(user)
    for rows <- Enum.chunk_every(changed, @chunk), do: Repo.insert_all(LastChange, rows)
    Receipts.forget_removed(user)
  end

  defp finish(user, result) do
    Categorizing.run(user.id)
    Receipts.clean_up()
    result
  end

  # A sync may hide one after this change, which undoing it must not show. So whether it
  # was Hidden is kept only if that was the change, and so is what Rules gave it.
  defp changed(before, now) do
    before = if before.by_rules == now.by_rules, do: Map.delete(before, :by_rules), else: before

    edit =
      if before.edit.hidden == now.edit.hidden,
        do: Map.delete(before.edit, :hidden),
        else: before.edit

    # A sync may also add receipts, of a duplicate, which undoing it must not take away.
    %{before | edit: edit, receipts: Receipts.difference(before.receipts, now.receipts)}
  end

  defp states(transactions) do
    ids = Enum.map(transactions, & &1.id)
    {answers, receipts} = {Duplicates.answers(ids), Receipts.kept_by(ids)}
    Map.new(transactions, &{&1.id, state(&1, answers[&1.id], receipts[&1.id] || [])})
  end

  # All that a User can change about one. What a bank says isn't in it.
  defp state(transaction, answers, receipts) do
    %{
      answers: answers,
      receipts: receipts,
      edit: Map.take(transaction.edit || %TransactionEdit{}, @edited),
      splits:
        for(
          s <- if(transaction.edit, do: transaction.edit.splits, else: []),
          do: %{category_id: s.category_id, amount: Decimal.normalize(s.amount)}
        ),
      typed: if(Account.manual?(transaction.account), do: Map.take(transaction, @typed)),
      by_rules: Rules.given(transaction)
    }
  end

  @doc """
  What `undo/1` would take back: how many Transactions, the name of one, and whether it was
  `:added`, `:deleted` or `:changed`. Nil if nothing.
  """
  def last(user) do
    # Every open page asks after each change, so this loads no more than it says.
    user
    |> last_changed()
    |> exclude(:preload)
    |> limit(1)
    |> select([transaction: t, edit: e, last: l], {t, e, l.before, over(count())})
    |> Repo.one()
    |> case do
      nil ->
        nil

      {one, edit, before, count} ->
        %{count: count, name: Transaction.name(%{one | edit: edit}), what: what(before)}
    end
  end

  defp what(%{"added" => true}), do: :added
  defp what(%{"deleted" => true}), do: :deleted
  defp what(_), do: :changed

  defp last_changed(user) do
    user
    |> Access.transactions(:undo)
    |> join(:inner, [transaction: t], l in LastChange,
      as: :last,
      on: l.transaction_id == t.id and l.user_id == ^user.id
    )
  end

  @doc "Takes back the User's last change, if there is one, and returns how many it was of."
  def undo(user) do
    fn ->
      UserLock.hold!(user.id)
      # Their Categories are kept from being deleted first. One that was being
      # deleted has then given its place to another, so they are read again.
      user |> before() |> categories() |> keep_categories()
      before = before(user)
      ids = Map.keys(before)
      now = chosen(ids)
      {whole, edited} = Enum.split_with(before, fn {_, b} -> b["added"] || b["deleted"] end)
      restore(Map.new(edited))
      added = for {id, %{"added" => true}} <- whole, do: id
      corrected(user, Map.take(now, added), %{})
      Repo.delete_all(from t in Transaction, where: t.id in ^added)

      deleted = for {id, %{"deleted" => true}} <- whole, do: id
      Repo.update_all(from(t in Transaction, where: t.id in ^deleted), set: [dropped_at: nil])

      Categorizing.forget(user.id, Enum.map(hidden(before), &elem(&1, 0)))
      corrected(user, now, chosen(ids))
      forget(user)
      Receipts.forget_removed(user)
      {:ok, map_size(before)}
    end
    |> then(&Hiding.telling(user.id, fn -> finish(user, Repo.transact(&1)) end))
    |> then(fn {:ok, count} -> count end)
  end

  defp hidden(before),
    do: for({id, %{"edit" => %{"hidden" => hidden}}} <- before, do: {id, hidden})

  defp before(user) do
    may_change = user |> last_changed() |> exclude(:preload) |> select([t], t.id)

    from(l in LastChange,
      where: l.user_id == ^user.id and l.transaction_id in subquery(may_change),
      select: {l.transaction_id, l.before}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp categories(before) do
    for {_, before} <- before,
        by_rules = before["by_rules"] || %{},
        id <-
          [by_rules["guessed_category_id"], before["edit"]["category_id"]] ++
            for(s <- (before["splits"] || []) ++ (by_rules["splits"] || []), do: s["category_id"]),
        id != nil,
        uniq: true,
        do: id
  end

  defp restore(before) do
    there = before |> categories() |> keep_categories()

    linked =
      for {_, %{"edit" => edit}} <- before,
          field <- ["refund_of_id", "transfer_to_id"],
          do: edit[field]

    linked = GuessedLinks.keep(linked)

    before
    |> Enum.map(fn {id, %{"edit" => edit} = before} ->
      edit = %TransactionEdit{} |> cast(edit, @edited) |> apply_changes() |> Map.take(@edited)
      category_id = if edit.category_id in there, do: edit.category_id
      # If what it paid back is no more, that is Spending's to guess again.
      gone = edit.refund_of_id != nil and edit.refund_of_id not in linked

      Map.merge(edit, %{
        transaction_id: id,
        category_id: category_id,
        # One kept by a version without this may have splits all the same.
        splits_chosen: edit.splits_chosen or before["splits"] not in [nil, []],
        refund_chosen: edit.refund_chosen and not gone,
        refund_of_id: if(gone, do: nil, else: edit.refund_of_id),
        transfer_to_id: if(edit.transfer_to_id in linked, do: edit.transfer_to_id)
      })
    end)
    |> Enum.map(&Map.delete(&1, :hidden))
    |> write_edits(@edited -- [:hidden])

    hidden = for {id, hidden} <- hidden(before), do: %{transaction_id: id, hidden: hidden}
    write_edits(hidden, [:hidden])

    restore_splits(before, there)
    for {_, before} <- before, do: Receipts.restore(before["receipts"])
    for {id, before} <- before, do: Duplicates.restore(id, before["answers"])
    Rules.restore(for({id, %{"by_rules" => given}} <- before, do: {id, given}), there)

    for {id, %{"typed" => %{} = typed}} <- before do
      typed = %Transaction{} |> cast(typed, @typed) |> apply_changes() |> Map.take(@typed)
      Repo.update_all(from(t in Transaction, where: t.id == ^id), set: Map.to_list(typed))
    end
  end

  # One kept by a version that had none stays as it is.
  defp restore_splits(before, categories) do
    before = for {id, %{"splits" => splits}} <- before, do: {id, splits}
    ids = for {id, _} <- before, do: id
    Repo.delete_all(from s in Split, where: s.transaction_id in ^ids)

    rows =
      for {id, splits} <- before,
          {%{"category_id" => category_id} = split, n} <- Enum.with_index(splits, 1),
          category_id in categories do
        %{
          id: Ecto.UUID.generate(),
          transaction_id: id,
          position: n,
          category_id: category_id,
          amount: Decimal.new(split["amount"])
        }
      end

    for rows <- Enum.chunk_every(rows, @chunk), do: Repo.insert_all(Split, rows)
  end

  defp forget(user) do
    last = from l in LastChange, where: l.user_id == ^user.id

    deleted =
      from l in last,
        where: fragment("? \\? 'deleted'", l.before),
        select: l.transaction_id

    Repo.delete_all(
      from t in Transaction, where: t.id in subquery(deleted) and not is_nil(t.dropped_at)
    )

    Repo.delete_all(last)
  end

  # Which of these there are. They can't be deleted before this is done.
  defp keep_categories(ids),
    do: Repo.all(from c in Category, where: c.id in ^ids, select: c.id, lock: "FOR KEY SHARE")

  @doc "For `Spending.Categories.delete/3`: what everyone can undo to one Category becomes another."
  def move_category(from, to) do
    for path <- [["edit", "category_id"], ["by_rules", "guessed_category_id"]] do
      Repo.update_all(
        from(l in LastChange,
          where: fragment("? #>> ?", l.before, type(^path, {:array, :string})) == ^from,
          update: [
            set: [
              before:
                fragment(
                  "jsonb_set(?, ?, to_jsonb(?::text))",
                  l.before,
                  type(^path, {:array, :string}),
                  ^to
                )
            ]
          ]
        ),
        []
      )
    end

    for path <- [["splits"], ["by_rules", "splits"]] do
      Repo.update_all(
        from(l in LastChange,
          where:
            fragment(
              "? #> ? @> ?",
              l.before,
              type(^path, {:array, :string}),
              ^[%{category_id: from}]
            ),
          update: [
            set: [
              before:
                fragment(
                  """
                  jsonb_set(?, ?, (
                    SELECT jsonb_agg(
                      CASE WHEN s ->> 'category_id' = ? THEN s || jsonb_build_object('category_id', ?::text) ELSE s END
                      ORDER BY n
                    )
                    FROM jsonb_array_elements(? #> ?) WITH ORDINALITY AS x(s, n)
                  ))
                  """,
                  l.before,
                  type(^path, {:array, :string}),
                  ^from,
                  ^to,
                  l.before,
                  type(^path, {:array, :string})
                )
            ]
          ]
        ),
        []
      )
    end
  end
end
