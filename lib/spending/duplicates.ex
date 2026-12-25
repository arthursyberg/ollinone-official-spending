defmodule Spending.Duplicates do
  @moduledoc """
  Possible duplicates (`Spending.PossibleDuplicate`): which there are, what the
  User says about them, and making two Transactions one.

  The one that the bank no longer has stays, with its id and all that its User
  did to it, and takes over what the bank says about the other. The User's work
  on the other is added to it: a new kind of work needs its place in `add_work/2`, and in
  `worked_on/1`.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Alerts,
    Categories,
    Clock,
    Edits,
    Hiding,
    PossibleDuplicate,
    Receipt,
    Receipts,
    Recurring,
    Refunds,
    Repo,
    Split,
    Transaction,
    TransactionEdit,
    Transfers
  }

  # What the bank says about one
  @said [
    :source_id,
    :date,
    :amount,
    :description,
    :merchant,
    :pending,
    :posted_at,
    :transacted_at
  ]

  @doc "The unanswered ones. Neither of the two is dropped."
  def open, do: where(there(), [d], not d.answered)

  @doc "All of which neither one is dropped."
  def there do
    from d in PossibleDuplicate,
      join: g in assoc(d, :gone),
      as: :gone,
      join: c in assoc(d, :came),
      as: :came,
      where: is_nil(g.dropped_at) and is_nil(c.dropped_at)
  end

  @doc """
  What to ask the User: each Transaction that the bank no longer has, with those
  it may have become. All there are, or only those about the one with that id.
  """
  @spec questions(Spending.User.t(), String.t() | nil) :: [{Transaction.t(), [Transaction.t()]}]
  def questions(user, id \\ nil) do
    pairs = if id, do: where(open(), [d], d.gone_id == ^id or d.came_id == ^id), else: open()
    may_change = user |> Access.transactions(:change) |> exclude(:preload) |> select([t], t.id)

    pairs =
      from(d in pairs,
        where: d.gone_id in subquery(may_change) and d.came_id in subquery(may_change),
        select: {d.gone_id, d.came_id}
      )
      |> Repo.all()

    ids = Enum.flat_map(pairs, &Tuple.to_list/1)
    by_id = user |> Access.transactions(:change) |> where([t], t.id in ^ids) |> Repo.all()
    by_id = Map.new(by_id, &{&1.id, &1})

    # A sync may take one away between the two.
    pairs
    |> Enum.filter(fn {gone, came} -> by_id[gone] && by_id[came] end)
    |> Enum.group_by(fn {gone, _} -> by_id[gone] end, fn {_, came} -> by_id[came] end)
    |> Enum.map(fn {gone, came} -> {gone, Enum.sort_by(came, &order/1, :desc)} end)
    |> Enum.sort_by(fn {gone, _} -> order(gone) end, :desc)
  end

  defp order(transaction), do: {Date.to_gregorian_days(transaction.date), transaction.id}

  @doc """
  The User says that the one is what the other became. `{:error, :answered}` if
  that is no longer asked.
  """
  def same(user, gone_id, came_id) do
    [gone, came] = for id <- [gone_id, came_id], do: Access.transaction!(user, id, :change)

    Edits.record(user, [gone.id], fn _ ->
      pair = where(open(), [d], d.gone_id == ^gone.id and d.came_id == ^came.id)

      if Repo.exists?(pair) do
        add_work(gone.id, came.id)
        Receipts.lend(came.id, gone.id)
        swap(gone.id, came.id)
        # What they dismissed about either, they saw.
        Alerts.move(came.id, gone.id)
        # The bank may bring the other back.
        Hiding.hide_alike([gone.id, came.id])
        set(came.id, dropped_at: Clock.now(), duplicate_of_id: gone.id)
        answer(from d in PossibleDuplicate, where: d.gone_id == ^gone.id)
        {:ok, gone.id}
      else
        {:error, :answered}
      end
    end)
  end

  @doc """
  The User says that this one, and all it is in question with, are purchases of
  their own.
  """
  def separate(user, id) do
    id = Access.transaction!(user, id, :change).id
    ids = together([id], [])

    Edits.record(user, ids, fn _ ->
      pairs = where(open(), [d], d.gone_id in ^ids or d.came_id in ^ids)

      if Repo.exists?(pairs) do
        ids = Repo.all(select(pairs, [d], [d.gone_id, d.came_id])) |> List.flatten()
        answer(from d in PossibleDuplicate, where: d.gone_id in ^ids and d.came_id in ^ids)
        {:ok, id}
      else
        {:error, :answered}
      end
    end)
  end

  defp together([], found), do: found

  defp together(ids, found) do
    found = ids ++ found

    from(d in open(), where: d.gone_id in ^ids or d.came_id in ^ids)
    |> select([d], [d.gone_id, d.came_id])
    |> Repo.all()
    |> List.flatten()
    |> Enum.uniq()
    |> Kernel.--(found)
    |> together(found)
  end

  defp answer(pairs), do: Repo.update_all(pairs, set: [answered: true])

  @doc "For `Spending.Sync`, which is sure: makes the two one, and forgets the other."
  def merge(gone_id, came_id) do
    add_work(gone_id, came_id)
    Receipts.move(came_id, gone_id)
    Refunds.move(came_id, gone_id)
    Transfers.move(came_id, gone_id)
    Recurring.move(came_id, gone_id)
    Alerts.move(came_id, gone_id)
    said = Repo.one!(from t in Transaction, where: t.id == ^came_id, select: map(t, @said))
    # Its id at the bank can be used again only once it is gone.
    Repo.delete_all(from t in Transaction, where: t.id == ^came_id)
    set(gone_id, [dropped_at: nil, duplicate_of_id: nil] ++ Map.to_list(said))
    forget(gone_id)
  end

  @doc "Nothing is asked about it any more, nor remembered, as it became another."
  def forget(gone_id),
    do: Repo.delete_all(from d in PossibleDuplicate, where: d.gone_id == ^gone_id)

  # What the bank says about each goes to the other.
  defp swap(a, b) do
    said =
      from(t in Transaction, where: t.id in ^[a, b], select: {t.id, map(t, @said)})
      |> Repo.all()
      |> Map.new()

    # No two may have one id at the bank, not even for a moment.
    set(a, source_id: nil)
    set(b, Map.to_list(said[a]))
    set(a, Map.to_list(said[b]))
  end

  defp set(id, fields),
    do: Repo.update_all(from(t in Transaction, where: t.id == ^id), set: fields)

  @doc """
  Which of these Pending ones have work of their User that would be lost with them, by id,
  and which they weren't asked about before.
  """
  def worked_on(transactions) do
    ids = for t <- transactions, t.pending, do: t.id
    answered = from d in PossibleDuplicate, where: d.gone_id in ^ids and d.answered
    ids = ids -- Repo.all(select(answered, [d], d.gone_id))

    edited =
      from e in TransactionEdit,
        where: e.transaction_id in ^ids,
        where:
          not is_nil(e.category_id) or not is_nil(e.merchant) or not is_nil(e.tags) or
            coalesce(e.note, "") != "" or e.splits_chosen or e.refund_chosen or e.no_transfer or
            not is_nil(e.transfer_to_id),
        select: e.transaction_id

    receipts =
      from r in Receipt,
        where: r.transaction_id in ^ids and not r.removed,
        select: r.transaction_id

    MapSet.new(Repo.all(edited) ++ Repo.all(receipts))
  end

  # What was decided about the first counts, but for the Category, of which the
  # latest choice does.
  defp add_work(to, from) do
    # Before any Transaction, as in `Spending.Categories.delete/3`.
    Categories.keep_all()
    edits = Repo.all(from e in TransactionEdit, where: e.transaction_id in ^[to, from])

    if other = Enum.find(edits, &(&1.transaction_id == from)) do
      own = Enum.find(edits, %TransactionEdit{}, &(&1.transaction_id == to))
      chosen = Enum.max_by([own, other], &chosen_at/1)
      refund = if own.refund_chosen, do: own, else: other
      transfer = if own.no_transfer or own.transfer_to_id, do: own, else: other

      work = %{
        transaction_id: to,
        category_id: chosen.category_id,
        category_at: chosen.category_at,
        merchant: own.merchant || other.merchant,
        note: notes(own.note, other.note),
        tags: own.tags && other.tags && TransactionEdit.add_tags(other.tags, own.tags),
        splits_chosen: own.splits_chosen or other.splits_chosen,
        refund_chosen: refund.refund_chosen,
        refund_of_id: refund.refund_of_id,
        no_transfer: transfer.no_transfer,
        transfer_to_id: transfer.transfer_to_id,
        hidden: own.hidden or other.hidden
      }

      work = %{work | tags: work.tags || own.tags || other.tags}

      Repo.insert_all(TransactionEdit, [work],
        on_conflict: {:replace, Map.keys(work) -- [:transaction_id]},
        conflict_target: :transaction_id
      )

      # The other keeps its own, for if this is undone.
      if other.splits_chosen and not own.splits_chosen do
        splits =
          Repo.all(
            from s in Split,
              where: s.transaction_id == ^from,
              select: map(s, [:position, :category_id, :amount])
          )

        Repo.insert_all(
          Split,
          for(s <- splits, do: Map.merge(s, %{id: Ecto.UUID.generate(), transaction_id: to}))
        )
      end
    end
  end

  defp chosen_at(%{category_id: nil}), do: -1
  defp chosen_at(%{category_at: nil}), do: 0
  defp chosen_at(%{category_at: time}), do: DateTime.to_unix(time, :microsecond)

  defp notes(own, other) when own in [nil, ""] or own == other, do: other
  defp notes(own, other) when other in [nil, ""], do: own
  defp notes(own, other), do: own <> "\n" <> other

  # Undoing, for `Spending.Edits`

  @doc "What the User answered about each of these, by id."
  def answers(ids) do
    separate =
      from(d in PossibleDuplicate,
        where: d.gone_id in ^ids and d.answered,
        select: {d.gone_id, d.came_id}
      )

    same =
      from(t in Transaction, where: t.duplicate_of_id in ^ids, select: {t.duplicate_of_id, t.id})

    [separate, same] = for query <- [separate, same], do: by_first(Repo.all(query))
    Map.new(ids, &{&1, %{separate: separate[&1] || [], same: same[&1] || []}})
  end

  defp by_first(pairs) do
    pairs
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, others} -> {id, Enum.sort(others)} end)
  end

  @doc "Takes back what was answered about it since `answers/1` gave this."
  def restore(id, %{"separate" => separate, "same" => same}) do
    now = answers([id])[id]

    for other <- now.same -- same do
      swap(id, other)
      Receipts.move_back(other, id)
      set(other, dropped_at: nil, duplicate_of_id: nil)
    end

    Repo.update_all(
      from(d in PossibleDuplicate, where: d.gone_id == ^id and d.came_id not in ^separate),
      set: [answered: false]
    )
  end

  # Kept by a version that had no such answers.
  def restore(_id, _), do: :ok
end
