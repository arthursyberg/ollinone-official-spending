defmodule SpendingWeb.AccountLive do
  @moduledoc "One Account: its balance and its Transactions."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts}

  @step 100

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    account = Accounts.get!(socket.assigns.current_user, id)
    {:ok, socket |> assign(page_title: Account.name(account), account: account) |> load(@step)}
  end

  @impl true
  def handle_event("more", _params, socket),
    do: {:noreply, load(socket, socket.assigns.limit + @step)}

  def handle_event("owed", %{"owed" => owed}, socket) do
    %{current_user: user, account: account} = socket.assigns
    Accounts.save_owed!(user, account, owed == "true")
    {:noreply, assign(socket, :account, Accounts.get!(user, account.id))}
  end

  defp load(socket, limit) do
    %{current_user: user, account: account} = socket.assigns
    {transactions, more} = Accounts.list_transactions(user, limit, account: account)
    assign(socket, limit: limit, transactions: transactions, more: more)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={Account.name(@account)}>
      <.panel title={Account.name(@account)}>
        <:aside>
          <.button navigate={~p"/accounts/#{@account}/edit"}>{gettext("Change")}</.button>
        </:aside>
        <p>
          {if Account.manual?(@account), do: gettext("Kept by hand"), else: gettext("From SimpleFIN")}{if @account.institution,
            do: ", " <> @account.institution}
        </p>
        <p :if={Account.kind(@account) != :other or @account.group}>
          {[
            Account.kind(@account) != :other && account_kind(Account.kind(@account)),
            @account.group
          ]
          |> Enum.filter(& &1)
          |> Enum.join(", ")}
        </p>
        <p :if={
          @account.chosen_name && @account.chosen_name != @account.name && !Account.manual?(@account)
        }>
          {gettext("Your bank calls it %{name}", name: @account.name)}
        </p>
        <.balance id="balance" class="balance" account={@account} />
        <.review :if={Account.to_review(@account) != []} account={@account} />
        <div
          :if={
            Account.owing?(@account) and not Account.manual?(@account) and
              not Decimal.equal?(@account.balance, 0)
          }
          class="actions"
        >
          <.button
            :if={:owed in Account.to_review(@account) or Decimal.positive?(@account.balance)}
            phx-click="owed"
            phx-value-owed="true"
          >
            {gettext("I owe it")}
          </.button>
          <.button
            :if={Decimal.negative?(@account.balance)}
            phx-click="owed"
            phx-value-owed="false"
          >
            {gettext("I don't owe it")}
          </.button>
        </div>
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

  attr :account, Account, required: true

  defp review(assigns) do
    ~H"""
    <div class="review">
      <.to_review />
      <ul>
        <li :if={:kind in Account.to_review(@account)}>
          {gettext("Spending isn't sure what kind of Account this is. Choose Change to say so.")}
        </li>
        <li :if={:owed in Account.to_review(@account)}>
          {gettext("Your bank doesn't say whether you owe this or it is in credit. Which is it?")}
        </li>
      </ul>
    </div>
    """
  end
end
