defmodule Spending.LeftToSpendPlan do
  @moduledoc """
  Left to Spend in one currency (`docs/adr/0004`), a pure function: `Spending.LeftToSpend`
  loads what it needs.

  It is what came `in` and the `paychecks` still expected, less what was `spent`, the
  `bills` still expected and the `savings` that Goals ask for this month. Transfers are in
  none of these. The savings are all that is planned, also what is set aside already:
  moving money into savings is a Transfer, so `left` would else go up with it.

    * `left` - below zero once the month is over by that much
    * `days` - how many come after today
    * `daily` - what is left for each of those, or nil without any or with nothing left
    * `even` - what a day's everyday spending is measured by: `daily`, or else what each
      day of the month could have had
    * `ended` - the month is an earlier one, so nothing is expected and it is no estimate
    * `everyday` - what was spent on each day, without Recurring Transactions
  """
  @enforce_keys [:currency, :month, :in, :spent, :everyday]
  defstruct [
    :currency,
    :month,
    :in,
    :spent,
    :everyday,
    :left,
    :days,
    :daily,
    :even,
    :ended,
    paychecks: Decimal.new(0),
    bills: Decimal.new(0),
    savings: Decimal.new(0)
  ]

  @type t :: %__MODULE__{
          currency: String.t(),
          month: Date.Range.t(),
          in: Decimal.t(),
          paychecks: Decimal.t(),
          spent: Decimal.t(),
          bills: Decimal.t(),
          savings: Decimal.t(),
          everyday: %{Date.t() => Decimal.t()},
          left: Decimal.t(),
          days: non_neg_integer,
          daily: Decimal.t() | nil,
          even: Decimal.t(),
          ended: boolean
        }

  @doc "Works out the rest of a plan that has the amounts. All but `left` are above zero."
  @spec plan(t, Date.t()) :: t
  def plan(%__MODULE__{month: month} = plan, today) do
    # Every digit is kept, as SQL would.
    {left, all} =
      Decimal.Context.with(%Decimal.Context{precision: 100}, fn ->
        left =
          plan.in
          |> Decimal.add(plan.paychecks)
          |> Decimal.sub(plan.spent)
          |> Decimal.sub(plan.bills)
          |> Decimal.sub(plan.savings)

        {left, plan.everyday |> Map.values() |> Enum.reduce(left, &Decimal.add/2)}
      end)

    days = max(Date.diff(month.last, today), 0)

    daily = if days > 0 and not Decimal.negative?(left), do: Decimal.div(left, days)
    even = daily || all |> Decimal.max(0) |> Decimal.div(Enum.count(month))
    ended = Date.after?(today, month.last)
    %{plan | left: left, days: days, daily: daily, even: even, ended: ended}
  end
end
