defmodule Spending.GoalPlan do
  @moduledoc """
  How far each Goal is, and what to set aside this month. It is a pure function:
  `Spending.Goals` loads what it needs.

  Goals are filled in the User's order. Each gets as much as its Accounts can give
  without taking anything from an earlier one, so it takes from an Account that a
  later one doesn't need if it can. No money counts for two.

  What to set aside each month is what was missing when this month began, spread
  over the months until the date. So it stays the same while the User sets it
  aside, and is worked out again next month. A Goal without a date, or whose date
  was in an earlier month, has none.

  What is `still` to set aside is only known for all Goals together: which of two
  Goals got the money put in an Account of both depends on their order alone. What
  was taken out this month is still to come back, and money moved between Accounts
  that count is no new money.
  """
  alias Spending.{Goal, Money}

  defstruct [:goal, :saved, :missing, :monthly, from: []]

  @typedoc "`from` is what each Account gives. `monthly` is nil without a date to save for."
  @type t :: %__MODULE__{
          goal: Goal.t(),
          saved: Decimal.t(),
          missing: Decimal.t(),
          monthly: Decimal.t() | nil,
          from: [{account_id, Decimal.t()}]
        }
  @type account_id :: String.t()
  @typedoc "By currency. `planned` is all that this month asks for, `still` what of it isn't there yet."
  @type this_month :: %{String.t() => %{planned: Decimal.t(), still: Decimal.t()}}

  @zero Decimal.new(0)

  @doc """
  `goals` are in order, with the `account_ids` that count. `now` and `before` are what
  each Account has, and had when the month began. `months` says how many there are
  until a date, this one included, or nil if it was in an earlier one.
  """
  @spec plan(
          [Goal.t()],
          %{account_id => Decimal.t()},
          %{account_id => Decimal.t()},
          (Date.t() -> pos_integer | nil)
        ) :: %{goals: [t], this_month: this_month}
  def plan(goals, now, before, months) do
    # Every digit is kept, as SQL would.
    Decimal.Context.with(%Decimal.Context{precision: 100}, fn ->
      given = fill(goals, now, & &1.amount)
      began = fill(goals, before, & &1.amount)

      plans =
        for goal <- goals do
          from = for id <- goal.account_ids, amount = given[{goal.id, id}], do: {id, amount}
          saved = saved(given, goal)

          %__MODULE__{
            goal: goal,
            saved: saved,
            missing: Decimal.sub(goal.amount, saved),
            monthly: monthly(goal, saved(began, goal), goal.date && months.(goal.date)),
            from: from
          }
        end

      %{goals: plans, this_month: this_month(plans, now, began)}
    end)
  end

  defp monthly(_, _, nil), do: nil

  defp monthly(goal, began, months) do
    missing = Decimal.sub(goal.amount, began)

    # Up, as the date would come too early for the rest
    missing
    |> Decimal.div(months)
    |> Decimal.round(Money.decimals(goal.currency), :ceiling)
    |> Decimal.min(missing)
  end

  defp this_month(plans, now, began) do
    # Where each should be when the month ends. One without a plan keeps what it had.
    ends = Map.new(plans, &{&1.goal.id, Decimal.add(saved(began, &1.goal), &1.monthly || @zero)})
    there = plans |> Enum.map(& &1.goal) |> fill(now, &ends[&1.id])

    for(plan <- plans, plan.monthly, do: plan)
    |> Enum.group_by(& &1.goal.currency)
    |> Map.new(fn {currency, plans} ->
      still = for %{goal: goal} <- plans, do: Decimal.sub(ends[goal.id], saved(there, goal))
      {currency, %{planned: sum(Enum.map(plans, & &1.monthly)), still: sum(still)}}
    end)
  end

  defp saved(given, goal), do: sum(for id <- goal.account_ids, do: given[{goal.id, id}] || @zero)

  defp sum(amounts), do: Enum.reduce(amounts, @zero, &Decimal.add/2)

  # What each Account gives each Goal, by both ids, when each wants `want.(goal)`. An
  # Account that is below zero has nothing.
  defp fill(goals, balances, want) do
    links = Map.new(goals, &{&1.id, Enum.filter(&1.account_ids, fn id -> balances[id] end)})

    {given, _} =
      Enum.reduce(goals, {%{}, balances}, &give(&2, &1.id, want.(&1), links))

    given
  end

  defp give({given, free} = state, goal, want, links) do
    route = if Decimal.positive?(want), do: route([{goal, []}], given, free, links, [])

    if route do
      [{_, last} | _] = route
      # Each earlier Goal on the way gives up one Account's money for another's.
      swaps = for {{giver, _}, {_, account}} <- Enum.zip(route, tl(route)), do: {giver, account}

      amount =
        Enum.reduce([want, free[last] | Enum.map(swaps, &given[&1])], &Decimal.min/2)

      given =
        Enum.reduce(route, given, &Map.update(&2, &1, amount, fn a -> Decimal.add(a, amount) end))

      given =
        Enum.reduce(swaps, given, fn swap, given ->
          left = Decimal.sub(given[swap], amount)
          if Decimal.positive?(left), do: %{given | swap => left}, else: Map.delete(given, swap)
        end)

      free = Map.update!(free, last, &Decimal.sub(&1, amount))
      give({given, free}, goal, Decimal.sub(want, amount), links)
    else
      state
    end
  end

  # The shortest way to money that is free: `[{goal, account}]`, from the last one, which
  # has it, back to the Goal that wants it.
  defp route([], _, _, _, _), do: nil

  defp route([{goal, way} | others], given, free, links, seen) do
    accounts = links[goal] -- seen

    if account = Enum.find(accounts, &Decimal.positive?(free[&1])) do
      [{goal, account} | way]
    else
      next = for a <- accounts, {{giver, ^a}, _} <- given, do: {giver, [{goal, a} | way]}
      route(others ++ next, given, free, links, seen ++ accounts)
    end
  end
end
