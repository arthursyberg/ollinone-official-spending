defmodule SpendingWeb.TransactionsLive do
  @moduledoc "Every Transaction in every Account, in one list."
  use SpendingWeb, :live_view
  alias Spending.Accounts

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(page_title: gettext("Transactions")) |> load()}
  end

  @impl true
  def handle_info(:transactions_changed, socket), do: {:noreply, load(socket)}

  defp load(socket), do: assign(socket, :accounts, Accounts.list(socket.assigns.current_user))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={gettext("Transactions")}>
      <.panel title={gettext("Accounts")}>
        <:aside>
          <div class="actions">
            <.button navigate={~p"/connections"}>{gettext("Connect SimpleFIN")}</.button>
            <.button navigate={~p"/accounts/new"}>{gettext("Add an Account")}</.button>
          </div>
        </:aside>
        <p :if={@accounts == []}>
          {gettext("Connect your banks, or add an Account to keep by hand.")}
        </p>
        <.account_cards :if={@accounts != []} accounts={@accounts} />
      </.panel>
      <.panel :if={@accounts != []} title={gettext("All Transactions")}>
        <.live_component
          module={SpendingWeb.TransactionsComponent}
          id="all-transactions"
          current_user={@current_user}
          none={gettext("There are none yet. Open an Account to add one.")}
        />
      </.panel>
    </Layouts.app>
    """
  end
end
