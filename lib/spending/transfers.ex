defmodule Spending.Transfers do
  @moduledoc """
  Links the Debit in one Account to the Credit it became in another of the same
  User, such as a paid card bill. Both still count; `Spending.Totals` names them
  as moved.

  A guess is stored with the Debit, apart from what its User says in
  `Spending.TransactionEdit`, and all are made again each time (`run/1`): another
  Transaction may make one unsure, or sure. It needs the same amount and
  currency, and only one pair that fits. A User may also link two that differ, as
  a bank may take a fee or change the money. `Spending.Transfer` is what counts.

  A Credit that pays back a purchase is no Transfer until its User says that it
  is no refund, and the other way round.
  """
  import Ecto.Query
  alias Spending.{Access, Edits, Find, Refund, Refunds, Repo, Transaction, TransactionEdit}
  alias Spending.{Transfer, User}

  # How many days after the Debit the Credit may be, and before it: a card often has
  # its payment before the bank that paid it says so.
  @most_days 5
  @early_days 3
  # Within how many days one of the same amount is offered
  @offer_days 30

  # Guessing

  @doc "For `Spending.Categorizing.run/1`, after the refunds: guesses again for all of the User's."
  @spec run(user_id :: String.t()) :: :ok
  def run(user_id) do
    {:ok, _} =
      Repo.transaction(fn ->
        # So that no sync or change of theirs is halfway.
        Repo.one!(
          from u in User, where: u.id == ^user_id, select: u.id, lock: "FOR NO KEY UPDATE"
        )

        links = user_id |> candidates() |> only_pairs()
        there = links |> Map.values() |> Refunds.keep() |> MapSet.new()
        had = had(user_id)

        for id <- Enum.uniq(Map.keys(links) ++ Map.keys(had)),
            # In a list, as `for` would leave out one that is nil.
            link <- [if(links[id] in there, do: links[id])],
            link != had[id] do
          Repo.update_all(from(t in Transaction, where: t.id == ^id),
            set: [guessed_transfer_to_id: link]
          )
        end
      end)

    :ok
  end

  defp had(user_id) do
    from(t in Transaction,
      join: a in assoc(t, :account),
      where: a.user_id == ^user_id and not is_nil(t.guessed_transfer_to_id),
      select: {t.id, t.guessed_transfer_to_id}
    )
    |> Repo.all()
    |> Map.new()
  end

  # Every Debit with every Credit that it could have become
  defp candidates(user_id) do
    open = open(user_id)

    from(d in subquery(where(open, [t], t.amount < 0)),
      join: c in subquery(where(open, [t], t.amount > 0)),
      on:
        c.amount == -d.amount and c.currency == d.currency and c.account_id != d.account_id and
          c.date <= date_add(d.date, @most_days, "day") and
          c.date >= date_add(d.date, ^(-@early_days), "day"),
      select: {d.id, c.id}
    )
    |> Repo.all()
  end

  # Those of which the User said nothing, and which are nothing else
  defp open(user_id) do
    from t in Transaction,
      as: :transaction,
      join: a in assoc(t, :account),
      left_join: e in assoc(t, :edit),
      left_join: g in assoc(t, :guessed_category),
      left_join: gp in assoc(g, :parent),
      where: a.user_id == ^user_id and is_nil(t.dropped_at),
      where: is_nil(e.no_transfer) or not e.no_transfer,
      where: t.id not in subquery(from x in Transfer, where: x.chosen, select: x.transaction_id),
      where: t.id not in subquery(from r in Refund, select: r.refund_id),
      # A paycheck may be as much as the rent.
      where: t.amount < 0 or is_nil(g.key) or g.key != "income",
      where: t.amount < 0 or is_nil(gp.key) or gp.key != "income",
      select: %{
        id: t.id,
        amount: t.amount,
        date: t.date,
        account_id: t.account_id,
        currency: a.currency
      }
  end

  defp only_pairs(pairs) do
    debits = Enum.frequencies_by(pairs, &elem(&1, 0))
    credits = Enum.frequencies_by(pairs, &elem(&1, 1))

    for {debit, credit} <- pairs,
        debits[debit] == 1,
        credits[credit] == 1,
        into: %{},
        do: {debit, credit}
  end

  # What a page shows

  @doc "The other side of it, or nil."
  @spec other(User.t(), Transaction.t()) :: Transaction.t() | nil
  def other(_user, %Transaction{transfer: nil}), do: nil

  def other(user, %Transaction{transfer: %{other_id: id}}),
    do: user |> Access.transactions() |> where([transaction: t], t.id == ^id) |> Repo.one()

  @doc "Whether its User said what it is: a Transfer or not."
  def chosen?(%Transaction{edit: edit, transfer: transfer}),
    do: (transfer != nil and transfer.chosen) or (edit != nil and edit.no_transfer)

  @doc """
  The newest `limit` that can be its other side, and whether there are more.
  `search` is a part of the name, or the amount; without it, only those of the
  same amount around the same time.
  """
  @spec others(User.t(), Transaction.t(), String.t(), pos_integer) :: {[Transaction.t()], boolean}
  def others(user, transaction, search, limit) do
    query = may_link(user, transaction)

    case String.trim(search) do
      "" ->
        %{amount: amount, account: %{currency: currency}, date: date} = transaction

        query
        |> where(
          [transaction: t, account: a],
          t.amount == ^Decimal.negate(amount) and a.currency == ^currency
        )
        |> where([transaction: t], t.date >= ^Date.add(date, -@offer_days))
        |> where([transaction: t], t.date <= ^Date.add(date, @offer_days))

      search ->
        Find.by_text(query, search)
    end
    |> Find.page(limit)
  end

  # The other way, in another of the User's own Accounts
  defp may_link(user, %Transaction{amount: amount, account_id: account_id}) do
    query =
      user
      |> Access.transactions(:change)
      |> where([transaction: t], t.account_id != ^account_id)
      |> where([transaction: t], t.id not in subquery(from r in Refund, select: r.refund_id))

    if Decimal.negative?(amount),
      do: where(query, [transaction: t], t.amount > 0),
      else: where(query, [transaction: t], t.amount < 0)
  end

  # What the User says

  @doc "The User says that the two are one Transfer. Either may come first."
  @spec link(User.t(), String.t(), String.t()) :: {:ok, String.t()} | {:error, :no_transfer}
  def link(user, id, other_id) do
    [one, other] = for id <- [id, other_id], do: Access.transaction!(user, id, :change)
    ids = [one.id, other.id | linked_to(user, [one.id, other.id])]

    Edits.record(user, ids, fn transactions ->
      one = Enum.find(transactions, &(&1.id == one.id))
      fits = user |> may_link(one) |> where([transaction: t], t.id == ^other.id) |> Repo.exists?()

      if fits and one.refund == nil and Refunds.keep([other.id]) != [] do
        {debit, credit} =
          if Decimal.negative?(one.amount), do: {one.id, other.id}, else: {other.id, one.id}

        unlink([debit, credit])
        say(debit, no_transfer: false, transfer_to_id: credit)
        say(credit, no_transfer: false, transfer_to_id: nil)
        {:ok, one.id}
      else
        {:error, :no_transfer}
      end
    end)
  end

  @doc "The User says that it is no Transfer. What was its other side may still be one, with another."
  @spec refuse(User.t(), String.t()) :: {:ok, String.t()}
  def refuse(user, id), do: alone(user, id, true)

  @doc "Takes back `link/3` or `refuse/2`, so that Spending guesses again."
  @spec leave(User.t(), String.t()) :: {:ok, String.t()}
  def leave(user, id), do: alone(user, id, false)

  defp alone(user, id, no_transfer) do
    id = Access.transaction!(user, id, :change).id

    Edits.record(user, [id | linked_to(user, [id])], fn _ ->
      unlink([id])
      say(id, no_transfer: no_transfer, transfer_to_id: nil)
      {:ok, id}
    end)
  end

  # The other sides of these, which change too
  defp linked_to(user, ids) do
    Repo.all(
      from x in Access.transfers(user),
        where: x.transaction_id in ^ids and x.chosen and x.other_id not in ^ids,
        select: x.other_id
    )
  end

  # Takes away what the User said of the Debits that became these Credits.
  defp unlink(ids) do
    same = from t in Transaction, where: t.id in ^ids or t.duplicate_of_id in ^ids, select: t.id

    Repo.update_all(from(e in TransactionEdit, where: e.transfer_to_id in subquery(same)),
      set: [transfer_to_id: nil]
    )
  end

  defp say(id, fields) do
    Repo.insert_all(TransactionEdit, [[{:transaction_id, id} | fields]],
      on_conflict: {:replace, Keyword.keys(fields)},
      conflict_target: :transaction_id
    )
  end

  @doc """
  For `Spending.SameAccounts`: takes away what the User said was a Transfer between
  two Accounts that are now this one.
  """
  def forget_within(account_id) do
    within = from t in Transaction, where: t.account_id == ^account_id, select: t.id

    from(e in TransactionEdit,
      where: e.transaction_id in subquery(within) and e.transfer_to_id in subquery(within)
    )
    |> Repo.update_all(set: [transfer_to_id: nil])
  end

  @doc "For `Spending.Duplicates.merge/2`: what became the one now became the other."
  def move(from, to) do
    Repo.update_all(from(t in Transaction, where: t.guessed_transfer_to_id == ^from),
      set: [guessed_transfer_to_id: to]
    )

    Repo.update_all(from(e in TransactionEdit, where: e.transfer_to_id == ^from),
      set: [transfer_to_id: to]
    )
  end
end
