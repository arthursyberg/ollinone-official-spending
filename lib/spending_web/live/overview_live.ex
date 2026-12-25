defmodule SpendingWeb.OverviewLive do
  use SpendingWeb, :live_view
  alias Spending.Accounts

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Overview"),
       accounts: Accounts.list(socket.assigns.current_user)
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:overview} title={gettext("Overview")}>
      <.panel title={gettext("Hello, %{name}", name: @current_user.username)}>
        <:aside>
          <div class="actions">
            <.button navigate={~p"/connections"}>{gettext("Connect SimpleFIN")}</.button>
            <.button navigate={~p"/accounts/new"}>{gettext("Add an Account")}</.button>
          </div>
        </:aside>
        <p :if={@accounts == []}>{gettext("There is no money to show yet.")}</p>
        <.account_cards :if={@accounts != []} accounts={@accounts} />
      </.panel>
    </Layouts.app>
    """
  end
end
