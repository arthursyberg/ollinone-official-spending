defmodule SpendingWeb.AccountDeleteLive do
  @moduledoc "Deletes an Account with all its history, after asking."
  use SpendingWeb, :live_view
  alias Spending.{Access, Account, SameAccounts}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    account = Access.account!(socket.assigns.current_user, id, :change)
    {:ok, assign(socket, page_title: gettext("Delete an Account"), account: account)}
  end

  @impl true
  def handle_event("delete", _params, socket) do
    SameAccounts.delete!(socket.assigns.current_user, socket.assigns.account.id)
    {:noreply, push_navigate(socket, to: ~p"/transactions")}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={gettext("Delete %{name}", name: Account.name(@account))} class="form">
        <p>
          {gettext(
            "All its Transactions, with what you changed in them and their receipts, are erased, for everyone. This can't be undone."
          )}
        </p>
        <p :if={!Account.manual?(@account)}>
          {gettext(
            "Later syncs won't bring it back. But if you connect SimpleFIN again, it may come as a new Account."
          )}
        </p>
        <div class="actions">
          <.button phx-click="delete">{gettext("Delete")}</.button>
          <.button navigate={~p"/accounts/#{@account}"}>{gettext("Cancel")}</.button>
        </div>
      </.panel>
    </Layouts.app>
    """
  end
end
