defmodule Spending.Totals do
  @moduledoc """
  What a User's Transactions in a period come to, one for each currency. This is
  the only place that adds up money for a period, and it starts from
  `Spending.Access`, so what a User can't see is never in a sum.

  Every Credit and Debit counts, whatever it was for (`docs/adr/0002`). `net` is
  the main number. `in` and `out`, both above zero, are each split into what was
  `moved` between the User's own Accounts and the `rest`. A side is moved only if the
  other one is in an Account that is the User's own, that is shared with them and they
  count, or that the selection names. What went to another Shared Account is spent for
  them, as it left what they add up.

  A selection says which Transactions, by all that is in it:

    * `:period`
    * `:accounts`: ids, or `:seen` for all that the User can see. Without it, one that is
      shared with the User is left out unless they count it.
    * `:currency`, `:way` (`:in` or `:out`) and `:moved` (a boolean, or `{:beyond, ids}`
      for all but what moved between two of those Accounts, which no address can ask for)
    * `:everyday`: `true` for those that are no Recurring Transactions, or the ids of
      those that are, from `Spending.Recurring.ids/1`, where they are known already
    * `:categories`: ids, each with what is in it, and nil for no Category. Of a
      Transaction that is split, only those parts add up.
    * `:merchants`: names, whether in capitals or not
    * `:tags`: with any of them
    * `:least` and `:most`: of the amount, without its sign
    * `:text`: in the name, the note, a tag or a Category's name, or the amount
    * `:to_review`: `true` for those To Review, which only who may change them has

  `list/2` adds up those that `only/3` keeps, so a total and the list behind it
  always agree. `by/3` adds up the same ones by month, Category or merchant.
  """
  import Ecto.Query
  import Spending.Find, only: [called: 2]
  alias Spending.{Access, Categories, Category, Duplicates, Locale, Recurring, Refund, Repo, User}

  defstruct [:currency, :net, :in, :out]

  @type part :: %{all: Decimal.t(), moved: Decimal.t(), rest: Decimal.t()}
  @type t :: %__MODULE__{currency: String.t(), net: Decimal.t(), in: part, out: part}
  @type selection :: %{
          optional(:period) => Date.Range.t(),
          optional(:accounts) => [String.t()] | :seen,
          optional(:currency) => String.t(),
          optional(:way) => :in | :out,
          optional(:moved) => boolean | {:beyond, [String.t()]},
          optional(:everyday) => true | [String.t()],
          optional(:categories) => [String.t() | nil],
          optional(:merchants) => [String.t()],
          optional(:tags) => [String.t()],
          optional(:least) => Decimal.t(),
          optional(:most) => Decimal.t(),
          optional(:text) => String.t(),
          optional(:to_review) => true
        }

  @doc "The totals of a selection, by currency. One without Transactions has none."
  @spec list(User.t(), selection) :: [t]
  def list(user, selection) do
    user
    |> each(selection)
    |> select_merge(^%{amount: amount(selection)})
    |> add_up()
    |> Repo.all()
    |> Enum.map(&totals/1)
  end

  @doc """
  The totals of a selection by month, day, Category, merchant or Account, and by currency, those with
  the least Net first. What comes with each is its:

    * month, one of the `{:months, ranges}` asked for, which follow each other
    * `:day`: a date
    * `:category`: an id, or nil for what has none. What is in another counts for that
      one. A refund is money in of what it pays back.
    * `:merchant`: a name, in one of the ways it is written
    * `:account`: an id
  """
  @spec by(
          User.t(),
          selection,
          {:months, [Date.Range.t()]} | :day | :category | :merchant | :account
        ) :: [{Date.Range.t() | Date.t() | String.t() | nil, t}]
  def by(user, selection, {:months, months}) do
    starts = Enum.map(months, & &1.first)

    user
    |> each(selection)
    |> select_merge([transaction: t], %{
      key: fragment("width_bucket(?, ?::date[])", t.date, ^starts)
    })
    |> select_merge(^%{amount: amount(selection)})
    |> grouped()
    |> Enum.map(fn {n, totals} -> {Enum.at(months, n - 1), totals} end)
  end

  def by(user, selection, :merchant) do
    user
    |> each(selection)
    |> select_merge([transaction: t, edit: e], %{
      key: fragment("min(?) OVER (PARTITION BY lower(?))", called(t, e), called(t, e))
    })
    |> select_merge(^%{amount: amount(selection)})
    |> grouped()
  end

  def by(user, selection, :day) do
    user
    |> each(selection)
    |> select_merge([transaction: t], %{key: t.date})
    |> select_merge(^%{amount: amount(selection)})
    |> grouped()
  end

  def by(user, selection, :account) do
    user
    |> each(selection)
    |> select_merge([account: a], %{key: a.id})
    |> select_merge(^%{amount: amount(selection)})
    |> grouped()
  end

  def by(user, selection, :category) do
    parts = where(Access.parts(user), [p], p.amount != 0)
    parts = if ids = selection[:categories], do: for_categories(parts, ids), else: parts

    from([transaction: t] in each(user, selection),
      join: p in subquery(parts),
      on: p.transaction_id == t.id,
      left_join: c in Category,
      on: c.id == p.category_id,
      select_merge: %{key: coalesce(c.parent_id, c.id), amount: p.amount}
    )
    |> grouped()
  end

  defp amount(selection) do
    if selection[:categories],
      do: dynamic([picked: p], p.amount),
      else: dynamic([transaction: t], t.amount)
  end

  defp each(user, selection) do
    user
    |> Access.transactions()
    |> exclude(:preload)
    |> only(user, selection)
    |> select([account: a, moved: m], %{currency: a.currency, moved: not is_nil(m.id)})
  end

  defp grouped(each) do
    from(t in add_up(each), group_by: t.key, select_merge: %{key: t.key})
    |> exclude(:order_by)
    |> order_by([t], [t.currency, sum(t.amount), t.key])
    |> Repo.all()
    |> Enum.map(&{&1.key, totals(&1)})
  end

  @doc """
  The totals of a selection by the Category of each part of a Transaction, by currency:
  `{category id, totals}`, with nil for what has none. What a Category has in it, such as
  Coffee in Eating out, is apart. A refund is money `in` of what it pays back. The
  selection has no `:categories`.

  With `shown_to`, they are what others may know of the User's totals
  (`Spending.Access.shown/3`): one other User, or `:others` for whoever it may be.
  """
  @spec by_category(User.t(), selection, nil | :others | User.t()) :: [{String.t() | nil, t}]
  def by_category(user, selection, shown_to \\ nil) do
    {transfers, parts} =
      case shown_to do
        %User{} -> {Access.transfers(user, shown_to), Access.parts(user, shown_to)}
        _ -> {Access.transfers(user), Access.parts(user)}
      end

    moved = from x in moved(transfers, user, selection), select: x.transaction_id
    query = user |> Access.transactions() |> exclude(:preload) |> only(user, selection)
    query = if shown_to, do: Access.shown(query, user, shown_to), else: query

    from([transaction: t, account: a] in query,
      join: p in subquery(parts),
      on: p.transaction_id == t.id,
      select: %{
        key: p.category_id,
        currency: a.currency,
        amount: p.amount,
        moved: t.id in subquery(moved)
      }
    )
    |> grouped()
  end

  defp add_up(each) do
    from t in subquery(each),
      group_by: t.currency,
      order_by: t.currency,
      select: %{
        currency: t.currency,
        net: sum(t.amount),
        in: coalesce(filter(sum(t.amount), t.amount > 0), 0),
        in_moved: coalesce(filter(sum(t.amount), t.amount > 0 and t.moved), 0),
        in_rest: coalesce(filter(sum(t.amount), t.amount > 0 and not t.moved), 0),
        out: coalesce(filter(sum(-t.amount), t.amount < 0), 0),
        out_moved: coalesce(filter(sum(-t.amount), t.amount < 0 and t.moved), 0),
        out_rest: coalesce(filter(sum(-t.amount), t.amount < 0 and not t.moved), 0)
      }
  end

  defp totals(sums) do
    %__MODULE__{
      currency: sums.currency,
      net: sums.net,
      in: %{all: sums.in, moved: sums.in_moved, rest: sums.in_rest},
      out: %{all: sums.out, moved: sums.out_moved, rest: sums.out_rest}
    }
  end

  @doc "Keeps the selected ones in a query of `Spending.Access.transactions/2` for the same User."
  @spec only(Ecto.Query.t(), User.t(), selection) :: Ecto.Query.t()
  def only(query, user, selection) do
    moved =
      from x in moved(Access.transfers(user), user, selection),
        distinct: true,
        select: %{id: x.transaction_id}

    query =
      from [transaction: t] in query,
        left_join: m in subquery(moved),
        as: :moved,
        on: m.id == t.id

    query =
      if selection[:accounts], do: query, else: where(query, [account: a], a.counted)

    Enum.reduce(selection, query, &narrow(&2, user, &1))
  end

  # Those whose other side is in what the User adds up
  defp moved(transfers, _user, %{accounts: :seen}), do: transfers

  defp moved(transfers, user, selection) do
    from x in transfers,
      join: o in assoc(x, :other),
      join: a in subquery(Access.accounts(user)),
      on: a.id == o.account_id,
      where: a.counted or a.id in ^(selection[:accounts] || [])
  end

  defp narrow(query, user, what) do
    case what do
      {:period, period} ->
        where(query, [transaction: t], t.date >= ^period.first and t.date <= ^period.last)

      {:accounts, :seen} ->
        query

      {:accounts, ids} ->
        where(query, [transaction: t], t.account_id in ^ids)

      {:currency, currency} ->
        where(query, [account: a], a.currency == ^currency)

      {:way, :in} ->
        where(query, [transaction: t], t.amount > 0)

      {:way, :out} ->
        where(query, [transaction: t], t.amount < 0)

      {:moved, true} ->
        where(query, [moved: m], not is_nil(m.id))

      {:moved, false} ->
        where(query, [moved: m], is_nil(m.id))

      {:moved, {:beyond, ids}} ->
        within =
          from x in Access.transfers(user),
            join: o in assoc(x, :other),
            where: o.account_id in ^ids,
            select: x.transaction_id

        where(query, [transaction: t], t.id not in subquery(within))

      {:everyday, true} ->
        narrow(query, user, {:everyday, user |> Recurring.list() |> Recurring.ids()})

      {:everyday, recurring} ->
        where(query, [transaction: t], t.id not in ^recurring)

      {:categories, ids} ->
        picked =
          from p in for_categories(Access.parts(user), ids),
            group_by: p.transaction_id,
            select: %{id: p.transaction_id, amount: sum(p.amount)}

        # A part may be zero, when the splits leave nothing. So may a Transaction.
        from [transaction: t] in query,
          join: p in subquery(picked),
          as: :picked,
          on: p.id == t.id,
          where: p.amount != 0 or t.amount == 0

      {:merchants, names} ->
        where(
          query,
          [transaction: t, edit: e],
          fragment(
            "lower(?) IN (SELECT lower(n) FROM unnest(?::text[]) n)",
            called(t, e),
            ^names
          )
        )

      {:tags, tags} ->
        where(
          query,
          [transaction: t, edit: e],
          fragment("COALESCE(?, ?) && ?::text[]", e.tags, t.tags_by_rule, ^tags)
        )

      {:least, amount} ->
        where(query, [transaction: t], fragment("abs(?)", t.amount) >= ^amount)

      {:most, amount} ->
        where(query, [transaction: t], fragment("abs(?)", t.amount) <= ^amount)

      {:text, text} ->
        where(query, ^says(user, text))

      {:to_review, true} ->
        where(
          query,
          [transaction: t, account: a, edit: e, moved: m],
          a.user_id == ^user.id and
            ((t.category_unsure and is_nil(e.category_id) and is_nil(m.id) and
                t.id not in subquery(from r in Refund, select: r.refund_id)) or
               t.id in subquery(from d in Duplicates.open(), select: d.gone_id) or
               t.id in subquery(from d in Duplicates.open(), select: d.came_id))
        )
    end
  end

  # The bank's own text is only for who the Account belongs to, as they may have given
  # it another name.
  defp says(user, text) do
    says =
      dynamic(
        [transaction: t, account: a, edit: e],
        fragment("strpos(lower(?), lower(?)) > 0", called(t, e), ^text) or
          fragment("strpos(lower(?), lower(?)) > 0", e.note, ^text) or
          (a.user_id == ^user.id and
             fragment("strpos(lower(?), lower(?)) > 0", t.description, ^text)) or
          fragment(
            "EXISTS (SELECT FROM unnest(COALESCE(?, ?)) tag WHERE strpos(lower(tag), lower(?)) > 0)",
            e.tags,
            t.tags_by_rule,
            ^text
          )
      )

    # Their names are in the User's language, which the database doesn't know.
    says =
      case Categories.named(text) do
        [] ->
          says

        ids ->
          picked =
            from p in Access.parts(user),
              where: p.category_id in ^ids and p.amount != 0,
              select: p.transaction_id

          dynamic([transaction: t], ^says or t.id in subquery(picked))
      end

    case Locale.parse(text) do
      {_, whole, decimals} ->
        amount = Decimal.new("0" <> whole <> "." <> decimals <> "0")
        dynamic([transaction: t], ^says or fragment("abs(?)", t.amount) == ^amount)

      :error ->
        says
    end
  end

  defp for_categories(parts, ids) do
    {none, ids} = Enum.split_with(ids, &is_nil/1)
    within = from c in Category, where: c.id in ^ids or c.parent_id in ^ids, select: c.id
    those = dynamic([p], p.category_id in subquery(within))
    where(parts, ^if(none == [], do: those, else: dynamic([p], is_nil(p.category_id) or ^those)))
  end
end
