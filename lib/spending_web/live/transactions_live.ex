defmodule SpendingWeb.TransactionsLive do
  @moduledoc "Every Transaction in every Account, in one list."
  use SpendingWeb, :live_view
  alias Spending.Accounts

  @step 100

  @impl true
  def mount(_params, _session, socket) do
    accounts = Accounts.list(socket.assigns.current_user)

    {:ok,
     socket |> assign(page_title: gettext("Transactions"), accounts: accounts) |> load(@step)}
  end

  @impl true
  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, socket.assigns.limit + @step)}

  defp load(socket, limit) do
    {transactions, more} = Accounts.list_transactions(socket.assigns.current_user, limit)
    assign(socket, limit: limit, transactions: transactions, more: more)
  end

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
        <p :if={@transactions == []}>
          {gettext("There are none yet. Open an Account to add one.")}
        </p>
        <.transaction_list :if={@transactions != []} transactions={@transactions} more={@more} />
      </.panel>
    </Layouts.app>
    """
  end
end
