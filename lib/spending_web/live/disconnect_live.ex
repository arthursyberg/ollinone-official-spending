defmodule SpendingWeb.DisconnectLive do
  @moduledoc "Ends a SimpleFIN Connection, after asking, as only a new setup token brings it back."
  use SpendingWeb, :live_view
  alias Spending.{Access, Connections, SimpleFIN}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    connection = Access.connection!(socket.assigns.current_user, id)
    {:ok, assign(socket, page_title: gettext("Disconnect SimpleFIN"), connection: connection)}
  end

  @impl true
  def handle_event("disconnect", _params, socket) do
    Connections.disconnect!(socket.assigns.current_user, socket.assigns.connection.id)
    {:noreply, push_navigate(socket, to: ~p"/connections")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:connections} title={@page_title}>
      <.panel title={@page_title} class="form">
        <p>
          {gettext(
            "Your Accounts and all their Transactions stay, but no longer update. To carry on in them later, connect with a new setup token."
          )}
        </p>
        <p>
          {gettext("Spending forgets its access. You can also take it away at SimpleFIN.")}
          <.link href={SimpleFIN.manage_url()} target="_blank" rel="noopener noreferrer">
            {gettext("Open SimpleFIN in a new tab")}
          </.link>
        </p>
        <div class="actions">
          <.button phx-click="disconnect">{gettext("Disconnect")}</.button>
          <.button navigate={~p"/connections"}>{gettext("Cancel")}</.button>
        </div>
      </.panel>
    </Layouts.app>
    """
  end
end
