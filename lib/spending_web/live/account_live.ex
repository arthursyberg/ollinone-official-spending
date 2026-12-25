defmodule SpendingWeb.AccountLive do
  @moduledoc "One Account: its balance and its Transactions."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Connections}
  alias SpendingWeb.SyncStatus

  @step 100

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    account = Accounts.get!(socket.assigns.current_user, id)
    connection = Connections.feeding(socket.assigns.current_user, account)

    {:ok,
     socket
     |> assign(page_title: account.name, account: account, connection: connection)
     |> load(@step)}
  end

  @impl true
  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, socket.assigns.limit + @step)}

  defp load(socket, limit) do
    %{current_user: user, account: account} = socket.assigns
    {transactions, more} = Accounts.list_transactions(user, limit, account: account)
    assign(socket, limit: limit, transactions: transactions, more: more)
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
        <SyncStatus.account_status account={@account} connection={@connection} user={@current_user} />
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
        <p :if={@transactions == []}>{gettext("There are none yet.")}</p>
        <.transaction_list
          :if={@transactions != []}
          transactions={@transactions}
          more={@more}
          show_account={false}
        />
      </.panel>
    </Layouts.app>
    """
  end
end
