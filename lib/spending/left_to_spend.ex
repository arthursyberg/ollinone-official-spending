defmodule Spending.LeftToSpend do
  @moduledoc """
  What a User can still spend in a month, by currency, over the Accounts they count as
  their own. The sum itself is in the pure `Spending.LeftToSpendPlan`.
  """
  alias Spending.{Goals, LeftToSpendPlan, Recurring, TimeZone, Totals, User}

  @zero Decimal.new(0)

  @doc """
  One for each currency, those of the User's Accounts first, or none for a month that
  hasn't begun. `accounts`, `plans` and `totals` are what `Spending.Accounts.list/1`,
  `Spending.Recurring.list/1` and `Spending.Totals.list/2` of that month give.
  """
  @spec list(User.t(), Date.Range.t(), [Spending.Account.t()], [Spending.RecurringPlan.t()], [
          Totals.t()
        ]) :: [LeftToSpendPlan.t()]
  def list(user, month, accounts, plans, totals) do
    today = TimeZone.today(user)

    if Date.after?(month.first, today),
      do: [],
      else: list(user, month, today, accounts, plans, totals)
  end

  defp list(user, month, today, accounts, plans, totals) do
    # Only this month still expects something.
    {expected, savings} =
      if today in month,
        do: {Recurring.still_expected(user, plans), Goals.plan(user).this_month},
        else: {%{}, %{}}

    totals = Map.new(totals, &{&1.currency, &1})
    everyday = everyday(user, month, plans)

    currencies =
      for(a <- accounts, a.counted, do: a.currency) ++
        Enum.sort(Map.keys(totals) ++ Map.keys(expected) ++ Map.keys(savings))

    for currency <- Enum.uniq(currencies) do
      total = totals[currency]
      expected = expected[currency]

      LeftToSpendPlan.plan(
        %LeftToSpendPlan{
          currency: currency,
          month: month,
          in: if(total, do: total.in.rest, else: @zero),
          spent: if(total, do: total.out.rest, else: @zero),
          paychecks: if(expected, do: expected.paychecks, else: @zero),
          bills: if(expected, do: expected.bills, else: @zero),
          savings: if(savings[currency], do: savings[currency].planned, else: @zero),
          everyday: everyday[currency] || %{}
        },
        today
      )
    end
  end

  # What was spent on each day, by currency
  defp everyday(user, month, plans) do
    selection = %{period: month, way: :out, moved: false, everyday: Recurring.ids(plans)}

    for {day, totals} <- Totals.by(user, selection, :day), reduce: %{} do
      days ->
        Map.update(
          days,
          totals.currency,
          %{day => totals.out.all},
          &Map.put(&1, day, totals.out.all)
        )
    end
  end
end
