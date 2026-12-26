defmodule SpendingWeb.AccountLive do
  @moduledoc "One Account: its balance and its Transactions."
  use SpendingWeb, :live_view

  alias Spending.{
    Account,
    Accounts,
    Connections,
    Holding,
    Loan,
    Locale,
    Money,
    SameAccounts,
    Sharing
  }

  alias SpendingWeb.{Net, SyncStatus}

  @impl true
  def mount(%{"id" => id}, _session, socket), do: {:ok, load(socket, id)}

  def refresh(socket) do
    send_update(SpendingWeb.TransactionsComponent, id: "account-transactions")
    load(socket)
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, socket |> assign(:month, Map.take(params, ["month"])) |> load_net()}

  @impl true
  def handle_event("owed", %{"owed" => owed}, socket) do
    Accounts.save_owed!(socket.assigns.current_user, socket.assigns.account, owed == "true")
    {:noreply, load(socket)}
  end

  def handle_event("closed", %{"closed" => closed}, socket) do
    Accounts.save_closed!(
      socket.assigns.current_user,
      socket.assigns.account.id,
      closed == "true"
    )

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

  defp load(socket), do: socket |> load(socket.assigns.account.id) |> load_net()

  defp load(socket, id) do
    user = socket.assigns.current_user
    account = Accounts.get!(user, id)

    assign(socket,
      page_title: Account.label(account),
      account: account,
      connection: Connections.feeding(user, account),
      viewers: if(account.shared_by, do: [], else: Sharing.viewers(user, id)),
      # They would show a viewer the shares that a Hidden purchase bought.
      holdings: if(account.shared_by, do: [], else: Holding.list(account)),
      payoff: Loan.payoff(user, account),
      earlier: SameAccounts.questions(user, account)
    )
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
      <.loan
        :if={Account.kind(@account) == :loan and @account.shared_by == nil}
        account={@account}
        payoff={@payoff}
      />
      <.holdings :if={@holdings != []} holdings={@holdings} />
      <Net.net net={@net} path={~p"/accounts/#{@account}"} />
      <.panel title={gettext("Transactions")}>
        <:aside>
          <.button
            :if={Account.manual?(@account) && !@account.shared_by}
            navigate={~p"/accounts/#{@account}/transactions/new"}
            data-shortcut="a"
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
  attr :payoff, :map, required: true

  defp loan(assigns) do
    ~H"""
    <.panel title={gettext("Paying it off")} id="payoff">
      <p :if={@payoff == nil}>
        {gettext("Choose Change to add its interest rate, and see when it is paid off.")}
      </p>
      <p :if={@payoff}>{paid_off(@payoff.paid_off)}</p>
      <p :if={@payoff}>
        {gettext("%{rate} interest a year.",
          rate: Locale.percent(Money.quantity(@account.interest_rate))
        )}
        <span :if={@payoff.payment && @payoff.guessed}>
          {gettext("Going by your last payments, you pay %{amount} a month.",
            amount: Money.format(@payoff.payment, @account.currency)
          )}
        </span>
        <span :if={@payoff.payment && !@payoff.guessed}>
          {gettext("You pay %{amount} a month.",
            amount: Money.format(@payoff.payment, @account.currency)
          )}
        </span>
      </p>
    </.panel>
    """
  end

  defp paid_off(:nothing_owed), do: gettext("You owe nothing on it.")
  defp paid_off(:never), do: gettext("What you pay doesn't cover the interest, so it never ends.")

  defp paid_off(:unknown),
    do: gettext("Choose Change to add what you pay each month, and see when it is paid off.")

  defp paid_off(date),
    do: gettext("Paid off around %{day}, if you go on like this.", day: day(date))

  attr :holdings, :list, required: true

  defp holdings(assigns) do
    ~H"""
    <.panel title={gettext("Holdings")}>
      <div class="table-scroll">
        <table id="holdings" class="numbers">
          <thead>
            <tr>
              <th scope="col">{gettext("Name")}</th>
              <th scope="col">{gettext("Shares")}</th>
              <th scope="col">{gettext("Value")}</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={holding <- @holdings}>
              <th scope="row">
                {holding.name}
                <small :if={holding.symbol && holding.symbol != holding.name}>{holding.symbol}</small>
              </th>
              <td>
                {if holding.shares, do: Money.quantity(holding.shares), else: gettext("Not given")}
              </td>
              <td>
                <.amount :if={holding.value} value={holding.value} currency={holding.currency} />
                <span :if={!holding.value}>{gettext("Not given")}</span>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </.panel>
    """
  end

  attr :account, Account, required: true

  defp shared(assigns) do
    ~H"""
    <div id="shared">
      <p>
        {if Account.frozen?(@account),
          do:
            gettext(
              "Its User was deleted. It stays here as it was then: it no longer updates, and nobody can change it."
            ),
          else:
            gettext("%{owner} shares this with you. You can look, but not change anything.",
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
            if Account.frozen?(@account),
              do: gettext("Remove this Account from your Spending? Nobody can share it again."),
              else:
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
        <li :for={account <- @earlier} :key={account.id} id={"earlier-#{account.id}"}>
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
