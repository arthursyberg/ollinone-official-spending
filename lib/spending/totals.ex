defmodule Spending.Totals do
  @moduledoc """
  What a User's Transactions in a period come to, one for each currency. This is
  the only place that adds up money for a period, and it starts from
  `Spending.Access`, so what a User can't see is never in a sum.

  Every Credit and Debit counts, whatever it was for (`docs/adr/0002`). `net` is
  the main number. `in` and `out`, both above zero, are each split into what was
  `moved` between the User's own Accounts and the `rest`. A side is moved only if
  the User can see the other side too.

  Without `:accounts`, one that is shared with the User is left out unless they
  count it.

  A selection says which Transactions: always `:period`, and `:accounts` (ids),
  `:currency`, `:way` (`:in` or `:out`) and `:moved` (a boolean) to have only some.
  `list/2` adds up those that `only/3` keeps, so a total and the list behind it
  always agree.
  """
  import Ecto.Query
  alias Spending.{Access, Repo, User}

  defstruct [:currency, :net, :in, :out]

  @type part :: %{all: Decimal.t(), moved: Decimal.t(), rest: Decimal.t()}
  @type t :: %__MODULE__{currency: String.t(), net: Decimal.t(), in: part, out: part}
  @type selection :: %{
          required(:period) => Date.Range.t(),
          optional(:accounts) => [String.t()],
          optional(:currency) => String.t(),
          optional(:way) => :in | :out,
          optional(:moved) => boolean
        }

  @doc "The totals of a selection, by currency. One without Transactions has none."
  @spec list(User.t(), selection) :: [t]
  def list(user, selection) do
    user
    |> Access.transactions()
    |> exclude(:preload)
    |> only(user, selection)
    |> group_by([account: a], a.currency)
    |> order_by([account: a], a.currency)
    |> select([transaction: t, account: a, moved: m], %{
      currency: a.currency,
      net: sum(t.amount),
      in: coalesce(filter(sum(t.amount), t.amount > 0), 0),
      in_moved: coalesce(filter(sum(t.amount), t.amount > 0 and not is_nil(m.id)), 0),
      in_rest: coalesce(filter(sum(t.amount), t.amount > 0 and is_nil(m.id)), 0),
      out: coalesce(filter(sum(-t.amount), t.amount < 0), 0),
      out_moved: coalesce(filter(sum(-t.amount), t.amount < 0 and not is_nil(m.id)), 0),
      out_rest: coalesce(filter(sum(-t.amount), t.amount < 0 and is_nil(m.id)), 0)
    })
    |> Repo.all()
    |> Enum.map(fn sums ->
      %__MODULE__{
        currency: sums.currency,
        net: sums.net,
        in: %{all: sums.in, moved: sums.in_moved, rest: sums.in_rest},
        out: %{all: sums.out, moved: sums.out_moved, rest: sums.out_rest}
      }
    end)
  end

  @doc "Keeps the selected ones in a query of `Spending.Access.transactions/2` for the same User."
  @spec only(Ecto.Query.t(), User.t(), selection) :: Ecto.Query.t()
  def only(query, user, %{period: period} = selection) do
    moved = from x in Access.transfers(user), distinct: true, select: %{id: x.transaction_id}

    query =
      from [transaction: t] in query,
        left_join: m in subquery(moved),
        as: :moved,
        on: m.id == t.id,
        where: t.date >= ^period.first and t.date <= ^period.last

    query =
      if selection[:accounts], do: query, else: where(query, [account: a], a.counted)

    Enum.reduce(selection, query, fn
      {:period, _}, query -> query
      {:accounts, ids}, query -> where(query, [transaction: t], t.account_id in ^ids)
      {:currency, currency}, query -> where(query, [account: a], a.currency == ^currency)
      {:way, :in}, query -> where(query, [transaction: t], t.amount > 0)
      {:way, :out}, query -> where(query, [transaction: t], t.amount < 0)
      {:moved, true}, query -> where(query, [moved: m], not is_nil(m.id))
      {:moved, false}, query -> where(query, [moved: m], is_nil(m.id))
    end)
  end
end
