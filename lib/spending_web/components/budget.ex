defmodule SpendingWeb.Budget do
  @moduledoc "How a Budget is drawn: a ring for each limit, with its amounts in words."
  use SpendingWeb, :html
  alias Spending.{BudgetPlan, Category, Money}
  alias SpendingWeb.{CategoryIcons, Selection}

  # Around the middle of the stroke, whose radius is 42
  @around 2 * :math.pi() * 42

  @doc """
  The limits of a Budget from `Spending.Budgets.list/1`. Each opens the Transactions
  behind it, but not for those the Budget is shared with.
  """
  attr :plan, BudgetPlan, required: true
  attr :most, :integer, default: nil, doc: "only so many, those with the largest share spent"

  def limits(assigns) do
    assigns = assign(assigns, :lines, fullest(assigns.plan.lines, assigns.most))

    ~H"""
    <ul class="limits">
      <li
        :for={line <- @lines}
        :key={line.category.id}
        id={"limit-#{@plan.budget.id}-#{line.category.id}"}
        data-category={Category.full_name(line.category)}
      >
        <.link :if={!@plan.budget.shared_by} navigate={behind(@plan, line)}>
          <.limit line={line} currency={@plan.budget.currency} />
        </.link>
        <div :if={@plan.budget.shared_by}>
          <.limit line={line} currency={@plan.budget.currency} />
        </div>
      </li>
    </ul>
    """
  end

  defp fullest(lines, nil), do: lines
  defp fullest(lines, most), do: lines |> Enum.sort_by(&share/1, :desc) |> Enum.take(most)

  defp behind(%{budget: budget, month: month}, line) do
    Selection.path(%{
      period: month,
      accounts: {:budget, budget.id},
      currency: budget.currency,
      categories: [line.category.id],
      moved: false
    })
  end

  attr :line, :map, required: true
  attr :currency, :string, required: true

  defp limit(assigns) do
    assigns =
      assign(assigns,
        over: Decimal.negative?(assigns.line.left),
        left: Money.format(Decimal.abs(assigns.line.left), assigns.currency),
        rolled: Money.format(Decimal.abs(assigns.line.rolled), assigns.currency)
      )

    ~H"""
    <svg viewBox="0 0 110 110" aria-hidden="true">
      <circle cx="55" cy="55" r="42" class="empty" />
      <circle
        cx="55"
        cy="55"
        r="42"
        class="spent"
        style={"stroke: var(--#{if @over, do: "over", else: "c#{@line.category.color}"})"}
        stroke-dasharray={filled(@line)}
        transform="rotate(-90 55 55)"
      />
      <circle cx="55" cy="55" r="51" />
      <circle cx="55" cy="55" r="33" />
      <g transform="translate(41 41) scale(1.167)">
        <CategoryIcons.paths name={@line.category.icon} />
      </g>
    </svg>
    <b class={["left", @over && "over"]}>
      {if @over,
        do: gettext("%{amount} over", amount: @left),
        else: gettext("%{amount} left", amount: @left)}
    </b>
    <span class="name">{Category.full_name(@line.category)}</span>
    <small>
      {gettext("%{spent} of %{limit} spent",
        spent: Money.format(@line.spent, @currency),
        limit: Money.format(@line.limit, @currency)
      )}
    </small>
    <small :if={Decimal.positive?(@line.rolled)} class="rolled">
      {gettext("with %{amount} left from before", amount: @rolled)}
    </small>
    <small :if={Decimal.negative?(@line.rolled)} class="rolled">
      {gettext("less %{amount} that was over before", amount: @rolled)}
    </small>
    """
  end

  # Only for drawing
  defp share(%{left: left, limit: limit, spent: spent}) do
    cond do
      Decimal.negative?(left) -> 1.0
      not Decimal.positive?(spent) -> 0.0
      true -> spent |> Decimal.div(limit) |> Decimal.to_float()
    end
  end

  defp filled(line) do
    "#{Float.round(share(line) * @around, 1)} #{Float.round(@around + 20, 1)}"
  end
end
