defmodule SpendingWeb.AccountLive do
  @moduledoc "One Account: its balance and its Transactions."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    account = Accounts.get!(socket.assigns.current_user, id)
    {:ok, assign(socket, page_title: account.name, account: account)}
  end

  @impl true
  def handle_info(:transactions_changed, socket) do
    %{current_user: user, account: account} = socket.assigns
    {:noreply, assign(socket, :account, Accounts.get!(user, account.id))}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@account.name}>
      <.panel title={@account.name}>
        <:aside>
          {if Account.manual?(@account), do: gettext("Kept by hand"), else: gettext("From SimpleFIN")}
        </:aside>
        <p :if={@account.institution}>{@account.institution}</p>
        <.amount id="balance" class="balance" value={@account.balance} currency={@account.currency} />
      </.panel>
      <.panel title={gettext("Transactions")}>
        <:aside>
          <.button
            :if={Account.manual?(@account)}
            navigate={~p"/accounts/#{@account}/transactions/new"}
          >
            {gettext("Add a Transaction")}
          </.button>
        </:aside>
        <.live_component
          module={SpendingWeb.TransactionsComponent}
          id="account-transactions"
          current_user={@current_user}
          account={@account}
          none={gettext("There are none yet.")}
        />
      </.panel>
    </Layouts.app>
    """
  end
end
