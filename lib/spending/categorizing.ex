defmodule Spending.Categorizing do
  @moduledoc """
  Gives Transactions a Category by itself, all of it on the Core.

  In order: the User's Rules (`Spending.Rules`), what was learned from them, then
  `Spending.MerchantList`, then "Other". A guess is stored with the Transaction, apart from what its User
  chooses (`Spending.TransactionEdit`), which it never touches.
  `Spending.Transaction.category/1` puts the two together.

  What is learned is read from the User's own choices: the latest for a merchant
  counts. So undoing one, or deleting its Category, needs nothing done here. Nothing
  is learned from a Hidden one, as others would see it at the next purchase there;
  `forget/2` makes guesses again that came from one. A sure guess stays when something else
  is learned, but one that wasn't sure follows the User's choice (`corrected/2`).

  A refund takes the Category of what it pays back over the guessed one, so
  `Spending.Refunds` guesses after this, and `Spending.Transfers` after that.
  """
  import Ecto.Query
  import Spending.Find, only: [merchant: 1]

  alias Spending.{
    Categories,
    Category,
    HiddenTransaction,
    MerchantList,
    Refunds,
    Repo,
    Rules,
    Transaction,
    TransactionEdit,
    Transfers,
    Updates,
    User,
    UserLock
  }

  # PostgreSQL takes 65,535 values at a time.
  @chunk 5000

  @doc """
  Guesses for all of a User's Transactions that need it: those without a chosen
  Category that are new or have another name now. A guess that was made stays.

  Call it after what changed them is committed. It locks the User first, as
  `Spending.UserDeletion` does, and does nothing if they are gone. Then it locks
  Categories before Transactions, as `Spending.Categories.delete/3` does.
  """
  @spec run(user_id :: String.t()) :: :ok
  def run(user_id) do
    if UserLock.run(user_id, fn -> sort(user_id) end) do
      Refunds.run(user_id)
      # A refund is no Transfer, so these come after.
      Transfers.run(user_id)
    end

    Updates.changed(user_id)
  end

  defp sort(user_id) do
    Categories.keep_all()
    # One that has its Category from them isn't waiting for a guess.
    Rules.give(user_id)
    transactions = waiting(user_id)

    if transactions != [] do
      categories = categories(user_id)
      learned = learned(user_id, transactions |> Enum.map(& &1.merchant) |> Enum.uniq())

      transactions
      |> Enum.map(&row(&1, guess(&1, learned, categories)))
      |> Enum.chunk_every(@chunk)
      |> Enum.each(&store/1)
    end
  end

  # One being changed right now is left to whoever changes it, who calls this next.
  defp waiting(user_id) do
    Repo.all(
      from t in Transaction,
        join: a in assoc(t, :account),
        left_join: e in assoc(t, :edit),
        where: a.user_id == ^user_id and is_nil(e.category_id),
        where:
          is_nil(t.guessed_category_id) or
            fragment("? IS DISTINCT FROM ?", t.guessed_from, coalesce(t.merchant, t.description)),
        lock: fragment("FOR NO KEY UPDATE OF ? SKIP LOCKED", t),
        select: %{
          id: t.id,
          name: coalesce(t.merchant, t.description),
          merchant: merchant(t),
          description: t.description,
          amount: t.amount
        }
    )
  end

  defp categories(user_id) do
    for top <- Categories.list(%User{id: user_id}),
        category <- [top | top.subcategories],
        id <- [category.id, category.key],
        id != nil,
        into: %{},
        do: {id, category}
  end

  # The Category the User last chose for each merchant, by the bank's name for it.
  defp learned(user_id, merchants) do
    Repo.all(
      from e in TransactionEdit,
        join: t in assoc(e, :transaction),
        join: a in assoc(t, :account),
        where: a.user_id == ^user_id and not is_nil(e.category_id),
        where: t.id not in subquery(from h in HiddenTransaction, select: h.transaction_id),
        where: merchant(t) in ^merchants,
        distinct: merchant(t),
        order_by: [desc_nulls_last: e.category_at, desc: t.date, desc: t.id],
        select: {merchant(t), e.category_id}
    )
    |> Map.new()
  end

  @doc """
  Before `run/1`, once these Transactions were hidden or shown: what has the same name is
  guessed again, unless its User or a Rule decided.
  """
  @spec forget(user_id :: String.t(), [String.t()]) :: :ok
  def forget(_user_id, []), do: :ok

  def forget(user_id, ids) do
    names =
      from t in Transaction,
        where: t.id in ^ids,
        select: merchant(t)

    from(t in Transaction,
      join: a in assoc(t, :account),
      where: a.user_id == ^user_id and not t.category_by_rule,
      where: merchant(t) in subquery(names)
    )
    |> Repo.update_all(set: [guessed_from: nil])

    :ok
  end

  @doc """
  Before `run/1`, once the User chose or took back the Category of these Transactions, each
  with the one they had chosen before, or nil: guesses again what else is from the same
  merchants and wasn't sure, or had its Category from that choice.
  """
  @spec corrected(user_id :: String.t(), %{String.t() => String.t() | nil}) :: :ok
  def corrected(_user_id, were) when were == %{}, do: :ok

  def corrected(user_id, were) do
    merchants =
      from(t in Transaction,
        where: t.id in ^Map.keys(were),
        select: {t.id, {merchant(t), t.amount > 0}}
      )
      |> Repo.all()
      # What a Credit is for says nothing of the Debits there.
      |> Enum.group_by(fn {_, there} -> there end, fn {id, _} -> were[id] end)

    keys =
      for {id, key} <- Repo.all(from c in Category, select: {c.id, c.key}),
          into: %{},
          do: {id, key}

    again =
      from(t in Transaction,
        join: a in assoc(t, :account),
        left_join: e in assoc(t, :edit),
        where: a.user_id == ^user_id and not t.category_by_rule and is_nil(e.category_id),
        where: merchant(t) in ^for({{merchant, _}, _} <- merchants, do: merchant),
        select: %{
          id: t.id,
          there: {merchant(t), t.amount > 0},
          name: coalesce(t.merchant, t.description),
          description: t.description,
          amount: t.amount,
          guessed: t.guessed_category_id,
          unsure: t.category_unsure
        }
      )
      |> Repo.all()
      |> Enum.filter(&is_map_key(merchants, &1.there))
      |> Enum.filter(fn t ->
        t.unsure or
          (t.guessed in merchants[t.there] and
             not match?({_, :sure}, listed(t, keys[t.guessed])))
      end)

    for ids <- again |> Enum.map(& &1.id) |> Enum.chunk_every(@chunk),
        do: Repo.update_all(from(t in Transaction, where: t.id in ^ids), set: [guessed_from: nil])

    :ok
  end

  # What the built-in list says, if it is that Category
  defp listed(transaction, key) do
    with {^key, sure} <- MerchantList.category(transaction), do: {key, sure}, else: (_ -> nil)
  end

  defp guess(transaction, learned, categories) do
    {id, sure} =
      with nil <- from_learned(transaction, learned),
           nil <- MerchantList.category(transaction),
           do: {"other", :unsure}

    case categories[id] do
      %{hidden: false} = category -> {category, sure}
      # They hid it because they don't use it.
      %{parent: %Category{hidden: false} = parent} -> {parent, sure}
      _ -> {categories["other"], :unsure}
    end
  end

  defp from_learned(transaction, learned) do
    if id = learned[transaction.merchant], do: {id, :sure}
  end

  defp row(transaction, {category, sure}),
    do: %{
      id: transaction.id,
      category_id: category.id,
      unsure: sure == :unsure,
      name: transaction.name
    }

  defp store(rows) do
    types = %{id: :binary_id, category_id: :binary_id, unsure: :boolean, name: :string}

    Repo.update_all(
      from(t in Transaction,
        join: g in values(rows, types),
        on: g.id == t.id,
        update: [
          set: [
            guessed_category_id: g.category_id,
            category_unsure: g.unsure,
            guessed_from: g.name
          ]
        ]
      ),
      []
    )
  end
end
