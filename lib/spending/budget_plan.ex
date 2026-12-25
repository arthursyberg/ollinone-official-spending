defmodule Spending.BudgetPlan do
  @moduledoc """
  How far a Budget is this month. It is a pure function: `Spending.Budgets` loads what it
  needs.

  A limit counts for its Category and all that is in it, less what came back. If the
  Budget rolls over, what is `left` of it, also below zero, goes on to the next month,
  from the month in which that was turned on, or in which the limit was added. Each month
  counts with the amount it had then.

  In a Budget for all the money, `to_assign` is what came in and is still in no Category:
  all that came in, less all that went out, less what is left in the Categories. So what is
  spent on something without an amount comes out of it, and nothing counts twice. It rolls
  over as the rest does, and is below zero when more is assigned than came in.
  """
  alias Spending.{Budget, BudgetLimit, Category}

  defstruct [:budget, :month, :lines, :to_assign]

  @typedoc """
  `amount` is that of this month alone and `rolled` what earlier ones left. Together they
  are the `limit`, of which `spent` is gone and `left` remains, below zero if it is over.
  """
  @type line :: %{
          category: Category.t(),
          amount: Decimal.t(),
          rolled: Decimal.t(),
          limit: Decimal.t(),
          spent: Decimal.t(),
          left: Decimal.t()
        }
  @type t :: %__MODULE__{
          budget: Budget.t(),
          month: Date.Range.t(),
          lines: [line],
          to_assign: Decimal.t() | nil
        }
  @typedoc "What came in less what went out, by Category id"
  @type nets :: %{(String.t() | nil) => Decimal.t()}

  @zero Decimal.new(0)

  @doc """
  `month_of` gives the owner's month with a day in it, `categories` are all by id, with
  their `parent`, and `net` gives the `t:nets/0` of a period.
  """
  @spec plan(
          Budget.t(),
          Date.Range.t(),
          (Date.t() -> Date.Range.t()),
          %{String.t() => Category.t()},
          (Date.Range.t() -> nets)
        ) :: t
  def plan(budget, month, month_of, categories, net) do
    # Every digit is kept, as SQL would.
    Decimal.Context.with(%Decimal.Context{precision: 100}, fn ->
      # Since when the money counts that is there for one since that day
      start = fn day ->
        if budget.rolls_since,
          do: Enum.min([month_of.(day).first, month.first], Date),
          else: month.first
      end

      limits =
        for {id, rows} <- Enum.group_by(budget.limits, & &1.category_id) do
          first = rows |> Enum.map(& &1.since) |> Enum.min(Date)
          {categories[id], rows, start.(Enum.max([first, budget.rolls_since || first], Date))}
        end

      all_since = start.(budget.rolls_since || month.first)

      nets =
        for first <- Enum.uniq([month.first, all_since | Enum.map(limits, &elem(&1, 2))]),
            into: %{},
            do: {first, net.(Date.range(first, month.last))}

      lines =
        for {category, rows, first} <- limits do
          within = for {id, c} <- categories, category.id in [id, c.parent_id], do: id
          sum = fn first -> sum(nets[first], within) end
          amount = amount(rows, month)

          given =
            for month <- months(first, month, month_of), reduce: @zero do
              sum -> Decimal.add(sum, amount(rows, month))
            end

          spent = Decimal.negate(sum.(month.first))
          left = Decimal.add(given, sum.(first))
          limit = Decimal.add(left, spent)

          %{
            category: category,
            amount: amount,
            rolled: Decimal.sub(limit, amount),
            limit: limit,
            spent: spent,
            left: left
          }
        end

      %__MODULE__{
        budget: budget,
        month: month,
        lines:
          Enum.sort_by(
            lines,
            &{&1.category |> Category.full_name() |> String.downcase(), &1.category.id}
          ),
        to_assign: if(budget.kind == :all, do: to_assign(nets[all_since], lines))
      }
    end)
  end

  defp to_assign(nets, lines) do
    all = nets |> Map.values() |> Enum.reduce(@zero, &Decimal.add/2)
    Enum.reduce(lines, all, &Decimal.sub(&2, &1.left))
  end

  defp months(first, last, month_of) do
    first
    |> month_of.()
    |> Stream.iterate(&month_of.(Date.add(&1.last, 1)))
    |> Enum.take_while(&(not Date.after?(&1.first, last.first)))
  end

  @doc "What the Categories with those ids come to together."
  @spec sum(nets, [String.t()]) :: Decimal.t()
  def sum(nets, ids),
    do: nets |> Map.take(ids) |> Map.values() |> Enum.reduce(@zero, &Decimal.add/2)

  @doc "The amount of one limit, all of whose `rows` these are, in a month."
  @spec amount([BudgetLimit.t()], Date.Range.t()) :: Decimal.t()
  def amount(rows, month),
    do: amount_on(rows, month.last) || Enum.min_by(rows, & &1.since, Date).amount

  @doc "Its amount on a day, or nil before it had one."
  @spec amount_on([BudgetLimit.t()], Date.t()) :: Decimal.t() | nil
  def amount_on(rows, day) do
    case Enum.reject(rows, &Date.after?(&1.since, day)) do
      [] -> nil
      rows -> Enum.max_by(rows, & &1.since, Date).amount
    end
  end
end
