defmodule Spending.Rules do
  @moduledoc """
  A User's Rules (`Spending.Rule`), and what they do to that User's Transactions.

  Every matching Rule has its say, in the User's order. For each thing the first
  one to set it wins: the name, the tags, the Category, and the splits, which a
  Rule above also settles by setting the Category.

  What they give is stored with the Transaction, apart from what its User decided
  (`Spending.TransactionEdit`), which always counts over it. Where the User chose
  the Category they give no splits, as those would take from it. A name that was
  typed, in a Manual Account, is the User's too.

  New Transactions go through all Rules, by `Spending.Categorizing.run/1`, and so
  does one whose name, text or amount becomes another. Past ones change only when
  the User says so for a Rule, and then only where that Rule wins. What a Rule
  gave stays when it is changed or deleted. Changing past ones is a change like any
  other, which its User can undo (`Spending.Edits`). The Rule itself then stays.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Categories,
    Edits,
    Money,
    Refund,
    Refunds,
    Repo,
    Rule,
    RuleSplit,
    SplitByRule,
    Transaction,
    Transfers,
    Updates,
    User,
    UserLock
  }

  # PostgreSQL takes 65,535 values at a time.
  @chunk 5000

  @doc "The User's Rules in their order, with their `:account`, `:category` and `:splits`."
  def list(user) do
    user
    |> Access.rules()
    |> order_by([r], [r.position, r.id])
    |> preload([:account, category: :parent, splits: ^with_category()])
    |> Repo.all()
  end

  # Joined, as a Category may be deleted between two queries
  defp with_category do
    from s in RuleSplit,
      join: c in assoc(s, :category),
      left_join: p in assoc(c, :parent),
      preload: [category: {c, parent: p}]
  end

  def get!(user, id), do: user |> Access.rule!(id) |> Repo.preload(:splits)

  def change(user, rule, params \\ %{}), do: Rule.changeset(rule, params, currency(user))

  @doc "The User's currency with the most decimals, in which a Rule's amounts are written."
  def currency(user) do
    from([account: a] in Access.accounts(user, :change), distinct: true, select: a.currency)
    |> Repo.all()
    |> Enum.sort()
    |> Enum.max_by(&Money.decimals/1, fn -> "USD" end)
  end

  @doc """
  What saving the Rule with `past: true` would do: how many past Transactions it
  matches, and how each one that would change is `{before, after}`, the newest
  first. It really does it, and takes it back.
  """
  @spec preview(User.t(), Rule.t(), map) ::
          {:ok, %{matches: non_neg_integer, changes: [{Transaction.t(), Transaction.t()}]}}
          | {:error, Ecto.Changeset.t()}
  def preview(user, rule, params) do
    result =
      Repo.transact(fn ->
        with {:ok, rule} <- write(user, rule, params) do
          matching = matching(user, rule)
          ids = Enum.map(matching, & &1.id)
          # A refund goes along with what it pays back.
          refunds = Repo.all(from r in Refund, where: r.purchase_id in ^ids, select: r.refund_id)
          ids = Enum.uniq(ids ++ refunds)

          before = look(user, ids)
          give_past(user, rule, matching)
          Refunds.run(user.id)
          Transfers.run(user.id)
          pairs = Enum.zip(before, look(user, ids))
          changes = for {was, is} <- pairs, seen(was) != seen(is), do: {was, is}
          {:error, {:preview, %{matches: length(matching), changes: changes}}}
        end
      end)

    with {:error, {:preview, preview}} <- result, do: {:ok, preview}
  end

  defp look(user, ids) do
    user
    |> Access.transactions(:change)
    |> where([transaction: t], t.id in ^ids)
    |> order_by([transaction: t], desc: t.date, desc: t.inserted_at, desc: t.id)
    |> Repo.all()
  end

  defp seen(transaction) do
    parts =
      for part <- Transaction.parts(transaction),
          do: {part.category_id, Decimal.normalize(part.amount)}

    {Transaction.name(transaction), Transaction.tags(transaction), parts}
  end

  @doc "Adds the Rule, after the others, or changes it. `past: true` also applies it to past Transactions."
  @spec save(User.t(), Rule.t(), map, past: boolean) ::
          {:ok, Rule.t()} | {:error, Ecto.Changeset.t()}
  def save(user, rule, params, opts) do
    if opts[:past] do
      Edits.record(user, fn ->
        with {:ok, rule} <- write(user, rule, params) do
          matching = matching(user, rule)

          give = fn _ ->
            give_past(user, rule, matching)
            {:ok, rule}
          end

          {:ok, Enum.map(matching, & &1.id), give}
        end
      end)
    else
      Repo.transact(fn -> write(user, rule, params) end)
    end
    |> tap(fn _ -> Updates.changed(user.id) end)
  end

  defp write(user, rule, params) do
    UserLock.hold!(user.id)
    # Before Transactions, as in `Spending.Categories.delete/3`.
    Categories.keep_all()
    rule = if rule.id, do: get!(user, rule.id), else: %Rule{user_id: user.id, splits: []}
    changeset = change(user, rule, params)

    if account_id = changeset.valid? && Ecto.Changeset.get_field(changeset, :account_id),
      do: Access.account!(user, account_id, :change)

    if rule.id do
      Repo.update(changeset)
    else
      last = user |> Access.rules() |> Repo.aggregate(:max, :position)
      changeset |> Ecto.Changeset.put_change(:position, (last || 0) + 1) |> Repo.insert()
    end
  end

  def delete!(user, id), do: user |> Access.rule!(id) |> Repo.delete!(allow_stale: true)

  @doc "Puts the Rule one place `:up` or `:down`, for Transactions to come."
  def move!(user, id, way) when way in [:up, :down] do
    {:ok, _} =
      Repo.transaction(fn ->
        UserLock.hold!(user.id)
        rule = Access.rule!(user, id)
        ids = user |> list() |> Enum.map(& &1.id)
        at = Enum.find_index(ids, &(&1 == rule.id))
        to = if way == :up, do: max(at - 1, 0), else: at + 1

        for {id, n} <-
              ids |> List.delete_at(at) |> List.insert_at(to, rule.id) |> Enum.with_index(1),
            do: Repo.update_all(from(r in Rule, where: r.id == ^id), set: [position: n])
      end)

    :ok
  end

  # What they do

  # What Rules look at, as a digest
  defmacrop looked_at(t) do
    quote do
      fragment(
        "md5(concat_ws(chr(31), trim_scale(?), ?, ?))",
        unquote(t).amount,
        unquote(t).merchant,
        unquote(t).description
      )
    end
  end

  @doc """
  For `Spending.Categorizing.run/1`, in its database transaction: gives all of the
  User's Transactions that are new, or have another name, text or amount now, what
  the Rules say.
  """
  def give(user_id) do
    # One being changed right now is left to whoever changes it, who calls this next.
    new =
      from([t] in transactions(user_id),
        where: fragment("? IS DISTINCT FROM ?", t.ruled_from, looked_at(t)),
        lock: fragment("FOR NO KEY UPDATE OF ? SKIP LOCKED", t)
      )
      |> Repo.all()

    if new != [] do
      rules = list(%User{id: user_id})
      none = %{category: nil, splits: [], name: nil, tags: nil}

      store(
        for t <- new do
          given = for {what, {_, value}} <- decide(rules, t), into: none, do: {what, value}
          {%{t | ruled_from: t.looked_at}, given}
        end
      )
    end
  end

  # The past Transactions that the Rule matches
  defp matching(user, rule) do
    from([t] in transactions(user.id),
      where: is_nil(t.dropped_at),
      lock: fragment("FOR NO KEY UPDATE OF ?", t)
    )
    |> Repo.all()
    |> Enum.filter(&matches?(rule, &1))
  end

  # What this Rule wins, and nothing of what others say
  defp give_past(user, %{id: id}, transactions) do
    rules = list(user)

    store(
      for t <- transactions do
        {t, for({what, {^id, value}} <- decide(rules, t), into: %{}, do: {what, value})}
      end
    )
  end

  # Undoing, for `Spending.Edits`

  @given [
    :guessed_category_id,
    :category_unsure,
    :guessed_from,
    :category_by_rule,
    :merchant_by_rule,
    :tags_by_rule,
    :ruled_from
  ]

  @doc "What the Rules gave a Transaction, or in their place was guessed."
  def given(transaction) do
    splits =
      for s <- transaction.splits_by_rule,
          do: %{
            position: s.position,
            category_id: s.category_id,
            amount: Decimal.normalize(s.amount)
          }

    transaction |> Map.take(@given) |> Map.put(:splits, splits)
  end

  @doc "Puts back what `given/1` gave, as `{id, given}`, with text keys. `categories` are those still there."
  def restore(all, categories) do
    there = &if(&1 in categories, do: &1)

    store_rows(
      for {id, given} <- all do
        fields =
          %Transaction{} |> Ecto.Changeset.cast(given, @given) |> Ecto.Changeset.apply_changes()

        category_id = there.(fields.guessed_category_id)

        fields
        |> Map.take([:id | @given])
        |> Map.merge(%{id: id, guessed_category_id: category_id})
      end
    )

    Repo.delete_all(
      from s in SplitByRule, where: s.transaction_id in ^Enum.map(all, &elem(&1, 0))
    )

    rows =
      for {id, %{"splits" => splits}} <- all, s <- splits, there.(s["category_id"]) do
        %{
          id: Ecto.UUID.generate(),
          transaction_id: id,
          position: s["position"],
          category_id: s["category_id"],
          amount: Decimal.new(s["amount"])
        }
      end

    for rows <- Enum.chunk_every(rows, @chunk), do: Repo.insert_all(SplitByRule, rows)
  end

  defp transactions(user_id) do
    from t in Transaction,
      join: a in assoc(t, :account),
      left_join: e in assoc(t, :edit),
      where: a.user_id == ^user_id,
      order_by: t.id,
      select: %{
        id: t.id,
        account_id: t.account_id,
        currency: a.currency,
        manual: is_nil(a.source_id),
        amount: t.amount,
        name: coalesce(t.merchant, t.description),
        description: t.description,
        chosen: not is_nil(e.category_id),
        looked_at: looked_at(t),
        # What `store/1` may change
        guessed_category_id: t.guessed_category_id,
        category_unsure: t.category_unsure,
        guessed_from: t.guessed_from,
        category_by_rule: t.category_by_rule,
        merchant_by_rule: t.merchant_by_rule,
        tags_by_rule: t.tags_by_rule,
        ruled_from: t.ruled_from
      }
  end

  # Of each thing that is set, which Rule wins and what it says
  defp decide(rules, transaction) do
    for rule <- rules, matches?(rule, transaction), reduce: %{} do
      won ->
        won
        |> win(:splits, rule, if(rule.splits != [] or rule.category_id, do: rule.splits))
        |> win(:category, rule, rule.category_id)
        |> win(:name, rule, rule.new_name)
        |> win(:tags, rule, rule.tags)
    end
  end

  defp win(won, _what, _rule, nil), do: won
  defp win(won, what, rule, value), do: Map.put_new(won, what, {rule.id, value})

  defp matches?(rule, t) do
    amount = Decimal.abs(t.amount)

    (rule.account_id == nil or rule.account_id == t.account_id) and
      (rule.direction == nil or rule.direction == :debit == Decimal.negative?(t.amount)) and
      (rule.min_amount == nil or not Decimal.lt?(amount, rule.min_amount)) and
      (rule.max_amount == nil or not Decimal.gt?(amount, rule.max_amount)) and
      (rule.merchant == nil or plain(rule.merchant) == plain(t.name)) and
      (rule.text == nil or
         Enum.any?([t.name, t.description], &String.contains?(plain(&1), plain(rule.text))))
  end

  # Neither case nor how many spaces makes a difference.
  defp plain(text), do: text |> String.downcase() |> String.split() |> Enum.join(" ")

  @stored %{
    id: :binary_id,
    guessed_category_id: :binary_id,
    category_unsure: :boolean,
    guessed_from: :string,
    category_by_rule: :boolean,
    merchant_by_rule: :string,
    tags_by_rule: {:array, :string},
    ruled_from: :string
  }

  # Takes `{transaction, given}`. What isn't in `given` stays as it is.
  defp store(all) do
    rows =
      for {t, given} <- all,
          given != %{},
          do: given |> Enum.reduce(t, &put/2) |> Map.take(Map.keys(@stored))

    store_rows(rows)
    store_splits(for {t, %{splits: splits}} <- all, do: {t, splits})
  end

  defp store_rows(rows) do
    for rows <- Enum.chunk_every(rows, @chunk) do
      Repo.update_all(
        from(t in Transaction,
          join: g in values(rows, @stored),
          on: g.id == t.id,
          update: [
            set: [
              guessed_category_id: g.guessed_category_id,
              category_unsure: g.category_unsure,
              guessed_from: g.guessed_from,
              category_by_rule: g.category_by_rule,
              merchant_by_rule: g.merchant_by_rule,
              tags_by_rule: g.tags_by_rule,
              ruled_from: g.ruled_from
            ]
          ]
        ),
        []
      )
    end
  end

  # `Spending.Categorizing` guesses again where there is none.
  defp put({:category, nil}, %{category_by_rule: true} = row),
    do: %{row | guessed_category_id: nil, category_by_rule: false}

  defp put({:category, nil}, row), do: row

  defp put({:category, id}, row) do
    %{
      row
      | guessed_category_id: id,
        category_unsure: false,
        guessed_from: row.name,
        category_by_rule: true
    }
  end

  defp put({:name, name}, row), do: %{row | merchant_by_rule: if(!row.manual, do: name)}
  defp put({:tags, tags}, row), do: %{row | tags_by_rule: tags}
  defp put({:splits, _}, row), do: row

  defp store_splits(all) do
    ids = for {t, _} <- all, do: t.id
    mine = where(SplitByRule, [s], s.transaction_id in ^ids)
    had = mine |> select([s], s.transaction_id) |> Repo.all() |> MapSet.new()
    if had != MapSet.new(), do: Repo.delete_all(mine)

    rows =
      for {t, splits} <- all,
          not t.chosen or t.id in had,
          row <- amounts(t, splits),
          do: row

    for rows <- Enum.chunk_every(rows, @chunk), do: Repo.insert_all(SplitByRule, rows)
  end

  # Rounded from one to the next, so that 100 percent leaves nothing.
  defp amounts(t, splits) do
    {rows, _} =
      Enum.map_reduce(splits, {0, Decimal.new(0)}, fn split, {percent, taken} ->
        percent = percent + split.percent

        to =
          t.amount
          |> Decimal.abs()
          |> Decimal.mult(percent)
          |> Decimal.div(100)
          |> Decimal.round(Money.decimals(t.currency))

        to = if percent == 100, do: Decimal.abs(t.amount), else: to

        row = %{
          id: Ecto.UUID.generate(),
          transaction_id: t.id,
          position: split.position,
          category_id: split.category_id,
          amount: Decimal.sub(to, taken)
        }

        {row, {percent, to}}
      end)

    Enum.filter(rows, &Decimal.positive?(&1.amount))
  end
end
