defmodule SpendingWeb.OverviewLive do
  use SpendingWeb, :live_view
  alias Spending.{Accounts, Alerts}
  alias SpendingWeb.Net

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    if connected?(socket), do: Alerts.subscribe(user)

    {:ok, socket |> assign(page_title: gettext("Overview")) |> load()}
  end

  defp load(socket) do
    user = socket.assigns.current_user
    assign(socket, accounts: Accounts.list(user), alerts: Alerts.check(user))
  end

  def refresh(socket), do: socket |> load() |> Net.refresh()

  @impl true
  def handle_info(:alerts_checked, socket),
    do: {:noreply, assign(socket, :alerts, Alerts.check(socket.assigns.current_user))}

  @impl true
  def handle_params(params, _uri, socket), do: {:noreply, Net.load(socket, params)}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:overview} title={gettext("Overview")}>
      <SpendingWeb.Alerts.strip alerts={@alerts} />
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
      <Net.net :if={@accounts != []} net={@net} path={~p"/"} />
    </Layouts.app>
    """
  end
end
