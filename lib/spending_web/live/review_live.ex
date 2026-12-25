defmodule SpendingWeb.ReviewLive do
  @moduledoc "What Spending acted on without being sure. Nothing waits for it."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts}

  @impl true
  def mount(_params, _session, socket) do
    accounts = Accounts.list(socket.assigns.current_user)
    {:ok, assign(socket, page_title: gettext("To Review"), accounts: accounts)}
  end

  @impl true
  def handle_info(:transactions_changed, socket), do: {:noreply, socket}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:review} title={gettext("To Review")}>
      <.panel :if={Enum.any?(@accounts, &(Account.to_review(&1) != []))} title={gettext("Accounts")}>
        <.account_cards accounts={@accounts} to_review />
      </.panel>
      <.panel title={gettext("Transactions")}>
        <p>
          {gettext(
            "Spending chose these Categories without being sure. Correct one, and it learns for next time. You can also leave them: they count either way."
          )}
        </p>
        <.live_component
          module={SpendingWeb.TransactionsComponent}
          id="transactions-to-review"
          current_user={@current_user}
          to_review
          none={gettext("There is nothing to review.")}
        />
      </.panel>
    </Layouts.app>
    """
  end
end
