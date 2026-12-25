defmodule SpendingWeb.BudgetsLive do
  @moduledoc "The User's Budgets this month, and those that are shared with them."
  use SpendingWeb, :live_view
  alias Spending.{Budgets, Money}
  alias SpendingWeb.Net

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(:page_title, gettext("Budgets")) |> refresh()}

  def refresh(socket),
    do: assign(socket, :plans, Budgets.list(socket.assigns.current_user))

  defp to_assign(%{to_assign: amount, budget: %{currency: currency}}) do
    text = Money.format(Decimal.abs(amount), currency)

    cond do
      Decimal.positive?(amount) ->
        gettext("%{amount} is still to assign.", amount: text)

      Decimal.negative?(amount) ->
        gettext("You assigned %{amount} more than there is so far.", amount: text)

      true ->
        gettext("All your money is assigned.")
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:budgets} title={@page_title}>
      <.panel title={gettext("Your Budgets")}>
        <:aside>
          <.button navigate={~p"/budgets/new"} data-shortcut="a">{gettext("Add a Budget")}</.button>
        </:aside>
        <p>
          {gettext(
            "A Budget says what may go to each Category in a month. What you get back is there to spend again, and what you move between your own Accounts doesn't count."
          )}
        </p>
        <p :if={@plans == []}>{gettext("You have no Budgets yet.")}</p>
      </.panel>
      <.panel
        :for={plan <- @plans}
        title={plan.budget.name}
        class="budget"
        id={"budget-#{plan.budget.id}"}
      >
        <:aside>
          <span class="months">
            <span>{Net.period(plan.month)}</span>
            <span :if={plan.budget.shared_by} class="owner">
              {gettext("%{owner}'s", owner: plan.budget.shared_by)}
            </span>
            <.button
              :if={!plan.budget.shared_by}
              class="share-budget"
              navigate={~p"/budgets/#{plan.budget}/share"}
              aria-label={gettext("Share %{name}", name: plan.budget.name)}
            >
              {gettext("Share")}
            </.button>
            <.button
              :if={!plan.budget.shared_by}
              class="change"
              navigate={~p"/budgets/#{plan.budget}"}
              aria-label={gettext("Change %{name}", name: plan.budget.name)}
            >
              {gettext("Change")}
            </.button>
          </span>
        </:aside>
        <p :if={plan.to_assign} class={["to-assign", Decimal.negative?(plan.to_assign) && "missed"]}>
          {to_assign(plan)}
        </p>
        <SpendingWeb.Budget.limits plan={plan} />
        <p :if={!plan.budget.shared_by && plan.budget.shares != []}>
          {gettext(
            "Others see this Budget too. What you hid from them counts here, but not in what they see."
          )}
        </p>
      </.panel>
    </Layouts.app>
    """
  end
end
