defmodule SpendingWeb.RulesLive do
  @moduledoc "The User's Rules in their order, to put in another one. Nobody else sees them."
  use SpendingWeb, :live_view
  alias Spending.{Account, Locale, Money, Rules}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("Your Rules"), said: nil) |> load()}

  @impl true
  def handle_event("move", %{"id" => id, "way" => way}, socket) when way in ["up", "down"] do
    Rules.move!(socket.assigns.current_user, id, String.to_existing_atom(way))
    socket = load(socket)
    n = Enum.find_index(socket.assigns.rules, &(&1.id == id)) + 1
    {:noreply, assign(socket, :said, gettext("It is number %{number} now.", number: n))}
  end

  def handle_event("delete", %{"id" => id}, socket) do
    Rules.delete!(socket.assigns.current_user, id)
    {:noreply, socket |> assign(:said, gettext("Deleted.")) |> load()}
  end

  defp load(socket) do
    user = socket.assigns.current_user
    assign(socket, rules: Rules.list(user), currency: Rules.currency(user))
  end

  # All that must fit, in words
  defp matches(rule, currency) do
    [
      rule.merchant && gettext("the merchant is “%{name}”", name: rule.merchant),
      rule.text && gettext("the text has “%{text}”", text: rule.text),
      rule.direction == :debit && gettext("money went out"),
      rule.direction == :credit && gettext("money came in"),
      amounts(
        rule.min_amount && Money.plain(rule.min_amount, currency),
        rule.max_amount && Money.plain(rule.max_amount, currency)
      ),
      rule.account && gettext("it is in %{account}", account: Account.name(rule.account))
    ]
    |> Enum.filter(& &1)
    |> Enum.join(", ")
  end

  defp amounts(nil, nil), do: nil
  defp amounts(same, same), do: gettext("the amount is %{amount}", amount: same)
  defp amounts(min, nil), do: gettext("the amount is %{amount} or more", amount: min)
  defp amounts(nil, max), do: gettext("the amount is %{amount} or less", amount: max)

  defp amounts(min, max),
    do: gettext("the amount is from %{min} to %{max}", min: min, max: max)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:rules} title={@page_title}>
      <.panel title={gettext("Your Rules")}>
        <:aside>
          <.button navigate={~p"/rules/new"} data-shortcut="a">{gettext("Add a Rule")}</.button>
        </:aside>
        <p>
          {gettext(
            "A Rule sorts the Transactions that match it. If several match, the first one that sets something wins. What you change by hand always stays. Only you see your Rules."
          )}
        </p>
        <p :if={@rules == []}>{gettext("You have no Rules yet.")}</p>
        <ol :if={@rules != []} class="rules" id="rules">
          <li :for={{rule, n} <- Enum.with_index(@rules, 1)} :key={rule.id} id={"rule-#{rule.id}"}>
            <span class="number" aria-hidden="true">{n}</span>
            <div class="rule">
              <p>{gettext("If %{what}", what: matches(rule, @currency))}</p>
              <div class="sets">
                <.category :if={rule.category} category={rule.category} />
                <span :for={split <- rule.splits} class="part">
                  <.category category={split.category} />
                  <small>{Locale.percent(split.percent)}</small>
                </span>
                <span :if={rule.new_name}>{gettext("Name: %{name}", name: rule.new_name)}</span>
                <.tags tags={rule.tags || []} />
              </div>
            </div>
            <div class="actions">
              <.button
                phx-click="move"
                phx-value-id={rule.id}
                phx-value-way="up"
                disabled={n == 1}
                aria-label={gettext("Move Rule %{number} up", number: n)}
              >
                {gettext("Up")}
              </.button>
              <.button
                phx-click="move"
                phx-value-id={rule.id}
                phx-value-way="down"
                disabled={n == length(@rules)}
                aria-label={gettext("Move Rule %{number} down", number: n)}
              >
                {gettext("Down")}
              </.button>
              <.button
                class="change"
                navigate={~p"/rules/#{rule}"}
                aria-label={gettext("Change Rule %{number}", number: n)}
              >
                {gettext("Change")}
              </.button>
              <.button
                phx-click="delete"
                phx-value-id={rule.id}
                data-confirm={gettext("Delete this Rule? What it changed stays as it is.")}
                aria-label={gettext("Delete Rule %{number}", number: n)}
              >
                {gettext("Delete")}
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
