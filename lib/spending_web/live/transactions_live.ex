defmodule SpendingWeb.TransactionsLive do
  @moduledoc "Every Transaction in every Account, in one list, or those behind a total (`SpendingWeb.Selection`)."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Totals}
  alias SpendingWeb.{Net, Selection}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: gettext("Transactions"))}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    selection = Selection.read(socket.assigns.current_user, params)
    {:noreply, socket |> assign(:selection, selection) |> load()}
  end

  @impl true
  def handle_info(:transactions_changed, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    %{current_user: user, selection: selection} = socket.assigns

    assign(socket,
      accounts: Accounts.list(user),
      totals: if(selection, do: Totals.list(user, selection), else: [])
    )
  end

  defp only(accounts, selection),
    do: for(a <- accounts, a.id in (selection[:accounts] || []), do: Account.label(a))

  @impl true
  def render(%{selection: %{}} = assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={gettext("Transactions")}>
      <.panel title={Net.title(@selection)}>
        <:aside>
          <.button patch={~p"/transactions"}>{gettext("Show all Transactions")}</.button>
        </:aside>
        <Net.sum selection={@selection} totals={@totals} />
        <p>
          {Enum.join([Net.period(@selection.period) | only(@accounts, @selection)], ", ")}
        </p>
        <.live_component
          module={SpendingWeb.TransactionsComponent}
          id="selected-transactions"
          current_user={@current_user}
          selection={@selection}
          none={gettext("There are none.")}
        />
      </.panel>
    </Layouts.app>
    """
  end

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
