defmodule SpendingWeb.AccountLive do
  @moduledoc "One Account: its balance and its Transactions."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Connections, SameAccounts, Sharing}
  alias SpendingWeb.{Net, SyncStatus}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    account = Accounts.get!(socket.assigns.current_user, id)
    connection = Connections.feeding(socket.assigns.current_user, account)
    viewers = if account.shared_by, do: [], else: Sharing.viewers(socket.assigns.current_user, id)

    {:ok,
     socket
     |> assign(
       page_title: Account.label(account),
       account: account,
       connection: connection,
       viewers: viewers
     )
     |> ask()}
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, socket |> assign(:month, Map.take(params, ["month"])) |> load_net()}

  @impl true
  def handle_event("owed", %{"owed" => owed}, socket) do
    Accounts.save_owed!(socket.assigns.current_user, socket.assigns.account, owed == "true")
    {:noreply, load(socket)}
  end

  def handle_event("same", %{"id" => id}, socket) do
    case SameAccounts.same(socket.assigns.current_user, socket.assigns.account.id, id) do
      {:ok, account} -> {:noreply, push_navigate(socket, to: ~p"/accounts/#{account}")}
      {:error, :answered} -> {:noreply, load(socket)}
    end
  end

  def handle_event("apart", _params, socket) do
    SameAccounts.apart(socket.assigns.current_user, socket.assigns.account.id)
    {:noreply, load(socket)}
  end

  # By someone it is shared with

  def handle_event("count", %{"counted" => counted}, socket) do
    Sharing.count!(socket.assigns.current_user, socket.assigns.account.id, counted == "true")
    {:noreply, load(socket)}
  end

  def handle_event("remove", _params, socket) do
    Sharing.remove!(socket.assigns.current_user, socket.assigns.account.id)
    {:noreply, push_navigate(socket, to: ~p"/transactions")}
  end

  @impl true
  def handle_info(:transactions_changed, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    %{current_user: user, account: account} = socket.assigns
    socket |> assign(:account, Accounts.get!(user, account.id)) |> ask() |> load_net()
  end

  defp ask(socket) do
    %{current_user: user, account: account} = socket.assigns
    assign(socket, :earlier, SameAccounts.questions(user, account))
  end

  defp load_net(socket), do: Net.load(socket, socket.assigns.month, [socket.assigns.account.id])

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={Account.label(@account)}>
      <.panel title={Account.name(@account)}>
        <:aside>
          <div :if={!@account.shared_by} class="actions">
            <.button navigate={~p"/accounts/#{@account}/share"}>{gettext("Share")}</.button>
            <.button navigate={~p"/accounts/#{@account}/edit"}>{gettext("Change")}</.button>
          </div>
        </:aside>
        <.shared :if={@account.shared_by} account={@account} />
        <p :if={@viewers != []} id="shared-with">
          {gettext("Shared with %{names}", names: Enum.map_join(@viewers, ", ", & &1.username))}
        </p>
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
        <SyncStatus.account_status account={@account} connection={@connection} user={@current_user} />
        <.review :if={Account.to_review(@account) != []} account={@account} />
        <.same :if={@earlier != []} earlier={@earlier} />
        <div
          :if={
            @account.shared_by == nil and Account.owing?(@account) and
              not Account.manual?(@account) and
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
      <Net.net net={@net} path={~p"/accounts/#{@account}"} />
      <.panel title={gettext("Transactions")}>
        <:aside>
          <.button
            :if={Account.manual?(@account) && !@account.shared_by}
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

  attr :account, Account, required: true

  defp shared(assigns) do
    ~H"""
    <div id="shared">
      <p>
        {gettext("%{owner} shares this with you. You can look, but not change anything.",
          owner: @account.shared_by
        )}
      </p>
      <p>
        {if @account.counted,
          do: gettext("It counts in your own totals."),
          else: gettext("It doesn't count in your own totals.")}
      </p>
      <div class="actions">
        <.button phx-click="count" phx-value-counted={to_string(!@account.counted)}>
          {if @account.counted,
            do: gettext("Leave it out of my totals"),
            else: gettext("Count it in my totals")}
        </.button>
        <.button
          phx-click="remove"
          data-confirm={
            gettext("Remove this Account from your Spending? Only %{owner} can share it again.",
              owner: @account.shared_by
            )
          }
        >
          {gettext("Remove")}
        </.button>
      </div>
    </div>
    """
  end

  attr :account, Account, required: true

  defp review(assigns) do
    ~H"""
    <div class="review">
      <.to_review />
      <ul>
        <li :if={:same in Account.to_review(@account)}>
          {gettext("This may be an Account you had here before.")}
        </li>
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

  attr :earlier, :list, required: true

  defp same(assigns) do
    ~H"""
    <div id="same" class="duplicate">
      <p>
        {gettext(
          "If it is, they become one, with all that is in both and what you changed. That can't be undone. Whoever you shared the earlier one with then sees all of it, and nobody else does."
        )}
      </p>
      <ul class="rows">
        <li :for={account <- @earlier}>
          <.link navigate={~p"/accounts/#{account}"}>
            <span>
              <b>{Account.name(account)}</b> {account.institution}
            </span>
          </.link>
          <.button
            phx-click="same"
            phx-value-id={account.id}
            aria-label={gettext("It's the same as %{account}", account: Account.name(account))}
          >
            {gettext("It's the same")}
          </.button>
        </li>
      </ul>
      <div class="actions">
        <.button phx-click="apart">{gettext("It's another Account")}</.button>
      </div>
    </div>
    """
  end
end
