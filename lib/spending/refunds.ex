defmodule Spending.Refunds do
  @moduledoc """
  Links a refund to the purchase it pays back. One purchase may have several.

  A guess is stored with the Transaction, apart from what its User says in
  `Spending.TransactionEdit`. All are made again each time (`run/1`), as a first
  sync brings in the oldest last. `Spending.Refund` is what counts.
  """
  import Ecto.Query
  alias Spending.{Access, Edits, Refund, Repo, Transaction, TransactionEdit, User}

  # How long after the purchase one is still guessed
  @most_days 180
  # A bank may date a refund a little before its purchase, which only the User can tell.
  @early_days 7
  # Money from people and Accounts, which is no refund though a Debit has the same name
  @no_shop ~w(atm check deposit interest payment payroll transfer venmo withdrawal zelle)

  # Guessing

  @doc "For `Spending.Categorizing.run/1`: guesses again for all of the User's Credits."
  @spec run(user_id :: String.t()) :: :ok
  def run(user_id) do
    {:ok, _} =
      Repo.transaction(fn ->
        # So that no sync or change of theirs is halfway.
        Repo.one!(
          from u in User, where: u.id == ^user_id, select: u.id, lock: "FOR NO KEY UPDATE"
        )

        links = guess(candidates(user_id), taken(user_id))
        there = links |> Map.values() |> keep()
        had = had(user_id)

        for id <- Enum.uniq(Map.keys(links) ++ Map.keys(had)),
            link = if(links[id] in there, do: links[id]),
            link != had[id] do
          Repo.update_all(from(t in Transaction, where: t.id == ^id),
            set: [guessed_refund_of_id: link]
          )
        end
      end)

    :ok
  end

  defp had(user_id) do
    from(t in Transaction,
      join: a in assoc(t, :account),
      where: a.user_id == ^user_id and not is_nil(t.guessed_refund_of_id),
      select: {t.id, t.guessed_refund_of_id}
    )
    |> Repo.all()
    |> Map.new()
  end

  # Each Credit with the purchases before it at the same shop that were as much or more.
  defp candidates(user_id) do
    from(t in Transaction,
      join: a in assoc(t, :account),
      left_join: e in assoc(t, :edit),
      left_join: g in assoc(t, :guessed_category),
      left_join: gp in assoc(g, :parent),
      join: p in Transaction,
      on:
        p.account_id == t.account_id and p.amount < 0 and is_nil(p.dropped_at) and
          fragment("lower(?)", coalesce(p.merchant, p.description)) ==
            fragment("lower(?)", coalesce(t.merchant, t.description)),
      where: a.user_id == ^user_id and t.amount > 0 and is_nil(t.dropped_at),
      where: is_nil(e.refund_chosen) or not e.refund_chosen,
      where: is_nil(g.key) or g.key != "income",
      where: is_nil(gp.key) or gp.key != "income",
      where: p.date <= t.date and p.date >= date_add(t.date, ^(-@most_days), "day"),
      where: -p.amount >= t.amount,
      order_by: [t.date, t.inserted_at, t.id, desc: p.date, desc: p.inserted_at, desc: p.id],
      select: %{
        id: t.id,
        amount: t.amount,
        name: fragment("lower(?)", coalesce(t.merchant, t.description)),
        purchase: %{id: p.id, amount: -p.amount}
      }
    )
    |> Repo.all()
    |> Enum.chunk_by(& &1.id)
    |> Enum.reject(fn [%{name: name} | _] ->
      ~r/[^\p{L}]+/u |> Regex.split(name) |> Enum.any?(&(&1 in @no_shop))
    end)
  end

  # What the User's own links already pay back of each purchase
  defp taken(user_id) do
    from(r in Refund,
      join: t in assoc(r, :refund),
      join: a in assoc(t, :account),
      join: e in assoc(t, :edit),
      where: a.user_id == ^user_id and e.refund_chosen,
      group_by: r.purchase_id,
      select: {r.purchase_id, sum(t.amount)}
    )
    |> Repo.all()
    |> Map.new()
  end

  # The latest purchase of exactly as much, or else the only one there is. With
  # several dearer ones, any would be a guess that says nothing.
  defp guess(candidates, taken) do
    {links, _} =
      for [%{id: id, amount: amount} | _] = rows <- candidates, reduce: {%{}, taken} do
        {links, taken} ->
          fitting =
            for %{purchase: p} <- rows,
                left = Decimal.sub(p.amount, Map.get(taken, p.id, 0)),
                not Decimal.lt?(left, amount),
                do: p

          case {Enum.find(fitting, &Decimal.equal?(&1.amount, amount)), fitting} do
            {nil, [only]} -> link(links, taken, id, only.id, amount)
            {nil, _} -> {links, taken}
            {same, _} -> link(links, taken, id, same.id, amount)
          end
      end

    links
  end

  defp link(links, taken, id, purchase_id, amount),
    do:
      {Map.put(links, id, purchase_id),
       Map.update(taken, purchase_id, amount, &Decimal.add(&1, amount))}

  @doc "Which of these Transactions there are. They can't be deleted before the database transaction ends."
  def keep(ids) do
    ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Repo.all(
      from t in Transaction,
        where: t.id in ^ids,
        order_by: t.id,
        select: t.id,
        lock: "FOR KEY SHARE"
    )
  end

  # What a page shows

  # What its User sees it called
  defmacrop called(t, e),
    do:
      quote(
        do:
          coalesce(
            unquote(e).merchant,
            coalesce(
              unquote(t).merchant_by_rule,
              coalesce(unquote(t).merchant, unquote(t).description)
            )
          )
      )

  @doc "The purchase that this pays back, or nil."
  @spec purchase(User.t(), Transaction.t()) :: Transaction.t() | nil
  def purchase(user, %Transaction{id: id}) do
    user
    |> Access.transactions()
    |> join(:inner, [transaction: t], r in Refund,
      on: r.purchase_id == t.id and r.refund_id == ^id
    )
    |> Repo.one()
  end

  @doc "The refunds of this purchase, the newest first."
  @spec refunds(User.t(), Transaction.t()) :: [Transaction.t()]
  def refunds(user, %Transaction{id: id}) do
    user
    |> Access.transactions()
    |> join(:inner, [transaction: t], r in Refund,
      on: r.refund_id == t.id and r.purchase_id == ^id
    )
    |> newest_first()
    |> Repo.all()
  end

  @doc """
  The newest `limit` purchases that this Credit can pay back, and whether there
  are more. `search` is a part of the name, or the amount; without it, only those
  with the same name.
  """
  @spec purchases(User.t(), Transaction.t(), String.t(), pos_integer) ::
          {[Transaction.t()], boolean}
  def purchases(user, refund, search, limit) do
    search = String.trim(search)

    query =
      user |> may_pay_back(refund) |> limit(^(limit + 1))

    query =
      case {search, Decimal.parse(search)} do
        {"", _} ->
          name = Transaction.name(refund)
          where(query, [transaction: t, edit: e], called(t, e) == ^name)

        {_, {amount, ""}} when is_integer(amount.coef) ->
          where(query, [transaction: t], t.amount == ^Decimal.negate(Decimal.abs(amount)))

        _ ->
          where(
            query,
            [transaction: t, edit: e],
            fragment("strpos(lower(?), lower(?)) > 0", called(t, e), ^search)
          )
      end

    found = query |> newest_first() |> Repo.all()
    {Enum.take(found, limit), length(found) > limit}
  end

  defp newest_first(query),
    do: order_by(query, [transaction: t], desc: t.date, desc: t.inserted_at, desc: t.id)

  defp may_pay_back(user, %Transaction{account: %{currency: currency}} = refund) do
    user
    |> Access.transactions(:change)
    |> where([transaction: t, account: a], t.amount < 0 and a.currency == ^currency)
    |> where([transaction: t], t.date <= ^Date.add(refund.date, @early_days))
  end

  # What the User says

  @doc "The User says which purchase it pays back, or with nil that it pays back none."
  @spec choose(User.t(), String.t(), String.t() | nil) :: {:ok, String.t()} | {:error, :no_refund}
  def choose(user, id, purchase_id) do
    # Only one that they could have found
    purchase_id = purchase_id && Access.transaction!(user, purchase_id, :change).id

    say(user, id, fn refund ->
      fits =
        purchase_id == nil or
          user
          |> may_pay_back(refund)
          |> where([transaction: t], t.id == ^purchase_id)
          |> Repo.exists?()

      # A purchase that was deleted just now doesn't fit either.
      if fits and keep([purchase_id]) == List.wrap(purchase_id),
        do: {:ok, %{refund_chosen: true, refund_of_id: purchase_id}},
        else: {:error, :no_refund}
    end)
  end

  @doc "Takes back `choose/3`, so that Spending guesses again."
  @spec leave(User.t(), String.t()) :: {:ok, String.t()} | {:error, :no_refund}
  def leave(user, id),
    do: say(user, id, fn _ -> {:ok, %{refund_chosen: false, refund_of_id: nil}} end)

  defp say(user, id, decide) do
    id = Access.transaction!(user, id, :change).id

    Edits.record(user, [id], fn [transaction] ->
      with true <- Decimal.positive?(transaction.amount),
           {:ok, fields} <- decide.(transaction) do
        Repo.insert_all(TransactionEdit, [Map.put(fields, :transaction_id, id)],
          on_conflict: {:replace, [:refund_chosen, :refund_of_id]},
          conflict_target: :transaction_id
        )

        {:ok, id}
      else
        false -> {:error, :no_refund}
        error -> error
      end
    end)
  end

  @doc "For `Spending.Duplicates.merge/2`: what paid back the one now pays back the other."
  def move(from, to) do
    Repo.update_all(from(t in Transaction, where: t.guessed_refund_of_id == ^from),
      set: [guessed_refund_of_id: to]
    )

    Repo.update_all(from(e in TransactionEdit, where: e.refund_of_id == ^from),
      set: [refund_of_id: to]
    )
  end
end
