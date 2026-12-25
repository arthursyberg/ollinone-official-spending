defmodule SpendingWeb.GoalsLive do
  @moduledoc "What the User saves for, how far each Goal is, and what to set aside this month."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Goals, Locale, Money}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("Goals"), said: nil) |> load()}

  @impl true
  def handle_event("move", %{"id" => id, "way" => way}, socket) when way in ["up", "down"] do
    Goals.move!(socket.assigns.current_user, id, String.to_existing_atom(way))
    socket = load(socket)
    n = Enum.find_index(socket.assigns.goals, &(&1.goal.id == id)) + 1
    {:noreply, assign(socket, :said, gettext("It is number %{number} now.", number: n))}
  end

  def refresh(socket), do: load(socket)

  defp load(socket) do
    user = socket.assigns.current_user
    %{goals: goals, this_month: month} = Goals.plan(user)

    assign(socket,
      goals: goals,
      month: Enum.sort(month),
      accounts: Map.new(Accounts.list_own(user), &{&1.id, &1}),
      today: SpendingWeb.Today.date(socket)
    )
  end

  # In whole percent, and 100 only when all of it is there
  defp percent(%{saved: saved, goal: goal}) do
    saved
    |> Decimal.mult(100)
    |> Decimal.div(goal.amount)
    |> Decimal.round(0, :down)
    |> Decimal.to_integer()
  end

  defp says(%{goal: goal, missing: missing} = plan, today) do
    amount = Money.format(missing, goal.currency)

    cond do
      Decimal.equal?(missing, 0) ->
        gettext("Reached")

      goal.date == nil ->
        gettext("%{amount} is missing. Set a date to see what to set aside each month.",
          amount: amount
        )

      Date.before?(goal.date, today) ->
        gettext("The date, %{day}, has passed. %{amount} is missing.",
          day: day(goal.date),
          amount: amount
        )

      Decimal.equal?(plan.monthly, 0) ->
        gettext("It was reached, but %{amount} is missing again.", amount: amount)

      true ->
        gettext("Set aside %{amount} each month to have it by %{day}.",
          amount: Money.format(plan.monthly, goal.currency),
          day: day(goal.date)
        )
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:goals} title={@page_title}>
      <.panel :if={@month != []} title={gettext("To set aside this month")} id="month">
        <div :for={{currency, month} <- @month} class="set-aside" data-currency={currency}>
          <p class="sides">
            <span>
              <.amount value={month.planned} currency={currency} /> {gettext("in all")}
            </span>
            <span>
              <.amount value={month.still} currency={currency} /> {gettext("still to set aside")}
            </span>
          </p>
          <p :if={Decimal.equal?(month.still, 0)}>{gettext("You are on track this month.")}</p>
        </div>
      </.panel>
      <.panel title={gettext("Your Goals")}>
        <:aside>
          <.button navigate={~p"/goals/new"} data-shortcut="a">{gettext("Add a Goal")}</.button>
        </:aside>
        <p>
          {gettext(
            "Each Goal counts the money in the Accounts you chose for it. Where two have the same Account, the first one gets its money first, and no money counts twice. Only you see your Goals."
          )}
        </p>
        <p :if={@goals == []}>{gettext("You have no Goals yet.")}</p>
        <ol :if={@goals != []} class="rules" id="goals">
          <li
            :for={{plan, n} <- Enum.with_index(@goals, 1)}
            :key={plan.goal.id}
            id={"goal-#{plan.goal.id}"}
          >
            <span class="number" aria-hidden="true">{n}</span>
            <div class="rule">
              <h3>{plan.goal.name}</h3>
              <div class="share" aria-hidden="true">
                <i :if={Decimal.positive?(plan.saved)} style={"width: #{percent(plan)}%"}></i>
              </div>
              <p class="sides">
                <span class="saved">
                  {gettext("%{saved} of %{amount}",
                    saved: Money.format(plan.saved, plan.goal.currency),
                    amount: Money.format(plan.goal.amount, plan.goal.currency)
                  )}
                </span>
                <span>{Locale.percent(percent(plan))}</span>
              </p>
              <p>{says(plan, @today)}</p>
              <p :if={plan.from != []} class="sides from">
                <span>{gettext("From")}</span>
                <.link :for={{id, amount} <- plan.from} navigate={~p"/accounts/#{id}"}>
                  {Account.name(@accounts[id])}
                  <.amount value={amount} currency={plan.goal.currency} />
                </.link>
              </p>
            </div>
            <div class="actions">
              <.button
                phx-click="move"
                phx-value-id={plan.goal.id}
                phx-value-way="up"
                disabled={n == 1}
                aria-label={gettext("Move %{name} up", name: plan.goal.name)}
              >
                {gettext("Up")}
              </.button>
              <.button
                phx-click="move"
                phx-value-id={plan.goal.id}
                phx-value-way="down"
                disabled={n == length(@goals)}
                aria-label={gettext("Move %{name} down", name: plan.goal.name)}
              >
                {gettext("Down")}
              </.button>
              <.button
                class="change"
                navigate={~p"/goals/#{plan.goal}"}
                aria-label={gettext("Change %{name}", name: plan.goal.name)}
              >
                {gettext("Change")}
              </.button>
            </div>
          </li>
        </ol>
        <p role="status">{@said}</p>
      </.panel>
    </Layouts.app>
    """
  end
end
