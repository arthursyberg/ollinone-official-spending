defmodule SpendingWeb.ReviewLive do
  @moduledoc "What Spending acted on without being sure. Nothing waits for it."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(:page_title, gettext("To Review")) |> load()}

  defp load(socket),
    do: assign(socket, :accounts, Accounts.list(socket.assigns.current_user))

  def refresh(socket) do
    send_update(SpendingWeb.DuplicatesComponent, id: "duplicates")
    send_update(SpendingWeb.TransactionsComponent, id: "transactions-to-review")
    load(socket)
  end

  @impl true
  # What was changed in the one is shown in the other as well.
  def handle_info(:transactions_changed, socket) do
    send_update(SpendingWeb.DuplicatesComponent, id: "duplicates")
    {:noreply, socket}
  end

  def handle_info({:answered, _id}, socket) do
    send_update(SpendingWeb.TransactionsComponent, id: "transactions-to-review")
    {:noreply, socket}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:review} title={gettext("To Review")}>
      <.panel :if={Enum.any?(@accounts, &(Account.to_review(&1) != []))} title={gettext("Accounts")}>
        <.account_cards accounts={@accounts} to_review />
      </.panel>
      <.live_component
        module={SpendingWeb.DuplicatesComponent}
        id="duplicates"
        current_user={@current_user}
      />
      <.panel title={gettext("Transactions")}>
        <p>
          {gettext(
            "Spending isn't sure of the Category of these, or whether they are duplicates. Correct a Category, and it learns for next time. You can also leave them: they count either way."
          )}
        </p>
        <.live_component
          module={SpendingWeb.TransactionsComponent}
          id="transactions-to-review"
          current_user={@current_user}
          selection={%{to_review: true, accounts: :seen}}
          none={gettext("There is nothing to review.")}
        />
      </.panel>
    </Layouts.app>
    """
  end
end
