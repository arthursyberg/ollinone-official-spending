defmodule Spending.Report do
  @moduledoc """
  A selection of `Spending.Totals` by month, Category and merchant, for each currency,
  and beside it the same for another period, if there is one to compare with. The page,
  the CSV and the PDF of a report are all drawn from this one, so they say the same.

  Every amount is from `Spending.Totals`, and the `selection` of a row is what is behind
  it. What moved between the User's own Accounts is in `total` and `months`, but not in
  the Categories and merchants, which come to `rest`.
  """
  alias Spending.{Category, Month, Repo, Totals, User}

  defmodule Row do
    @moduledoc """
    A month (`name` is its days), a Category (`category` is nil for what has none) or a
    merchant. `now` and, when comparing, `before` are its totals, zero if it had none.
    """
    defstruct [:name, :category, :selection, :now, :before]
    @type t :: %__MODULE__{}
  end

  defstruct [:currency, :period, :before, :total, :rest, :months, :categories, :merchants]

  @type t :: %__MODULE__{
          currency: String.t(),
          period: Date.Range.t(),
          before: Date.Range.t() | nil,
          total: Row.t(),
          rest: Row.t(),
          months: [Row.t()],
          categories: [Row.t()],
          merchants: [Row.t()]
        }

  @doc "The report of a selection, which has a period, for each currency in it."
  @spec list(User.t(), Totals.selection(), Date.Range.t() | nil) :: [t]
  def list(user, %{period: period} = selection, before \\ nil) do
    rest = Map.put(selection, :moved, false)
    months = Month.all_of(user, period)

    both = fn selection, sums ->
      sides(sums.(selection), before && sums.(%{selection | period: before}))
    end

    whole = fn selection -> for t <- Totals.list(user, selection), do: {nil, t} end
    total = both.(selection, whole)
    without_moved = both.(rest, whole)
    by_month = sides(Totals.by(user, selection, {:months, months}), nil)
    by_category = both.(rest, &Totals.by(user, &1, :category))
    by_merchant = both.(rest, &Totals.by(user, &1, :merchant))
    categories = Map.new(Repo.all(Category), &{&1.id, &1})

    for currency <- currencies(total) do
      selection = Map.put(selection, :currency, currency)
      rest = Map.put(rest, :currency, currency)

      %__MODULE__{
        currency: currency,
        period: period,
        before: before,
        total: row(%Row{selection: selection}, total, nil, currency),
        rest: row(%Row{selection: rest}, without_moved, nil, currency),
        months:
          for month <- months do
            row(
              %Row{name: month, selection: %{selection | period: month}},
              by_month,
              month,
              currency
            )
          end,
        categories:
          for id <- keys(by_category, currency) do
            within = within(selection[:categories], id, categories)

            row(
              %Row{category: categories[id], selection: Map.put(rest, :categories, within)},
              by_category,
              id,
              currency
            )
          end,
        merchants:
          for name <- keys(by_merchant, currency) do
            row(
              %Row{name: name, selection: Map.put(rest, :merchants, [name])},
              by_merchant,
              name,
              currency
            )
          end
      }
    end
  end

  @doc "Whether a Category or merchant took money or brought some, now or else before."
  @spec way(Row.t()) :: :in | :out
  def way(%Row{now: now, before: before}) do
    net = if before && Decimal.equal?(now.net, 0), do: before.net, else: now.net
    if Decimal.positive?(net), do: :in, else: :out
  end

  @doc "How much more was left in the period than in the one before."
  def change(%Row{now: now, before: before}), do: Decimal.sub(now.net, before.net)

  @doc "The report without what it is compared with, for one that had nothing then."
  @spec alone(t) :: t
  def alone(%__MODULE__{} = report) do
    rows = &Enum.map(&1, fn row -> %{row | before: nil} end)

    %{
      report
      | before: nil,
        total: %{report.total | before: nil},
        rest: %{report.rest | before: nil},
        categories: rows.(report.categories),
        merchants: rows.(report.merchants)
    }
  end

  # Of the Categories selected, those that count for this one
  defp within(nil, id, _), do: [id]

  defp within(selected, id, categories) do
    if id in selected,
      do: [id],
      else: for(s <- selected, s != nil, categories[s].parent_id == id, do: s)
  end

  # The totals of both periods, to find by what they are of, and all that they are of:
  # first what is in the period, with the most spent on top, then what was only before
  defp sides(now, before) do
    index = &Map.new(&1, fn {key, t} -> {{t.currency, same(key)}, t} end)

    %{
      keys: for({key, t} <- now ++ (before || []), do: {t.currency, key}),
      now: index.(now),
      before: before && index.(before)
    }
  end

  defp currencies(sides),
    do: for({currency, _} <- sides.keys, uniq: true, do: currency) |> Enum.sort()

  defp keys(sides, currency),
    do: for({^currency, key} <- sides.keys, do: key) |> Enum.uniq_by(&same/1)

  defp row(row, %{now: now, before: before}, key, currency) do
    totals = &Map.get(&1, {currency, same(key)}, none(currency))
    %{row | now: totals.(now), before: before && totals.(before)}
  end

  # A merchant is the same however it is written.
  defp same("" <> name), do: String.downcase(name)
  defp same(key), do: key

  defp none(currency) do
    zero = Decimal.new(0)
    part = %{all: zero, moved: zero, rest: zero}
    %Totals{currency: currency, net: zero, in: part, out: part}
  end
end
