defmodule SpendingWeb.AccountShareLive do
  @moduledoc "Shares an Account with Users its owner names, one at a time, and stops that."
  use SpendingWeb, :live_view
  alias Spending.{Access, Account, Sharing}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    account = Access.account!(socket.assigns.current_user, id, :change)

    {:ok,
     socket
     |> assign(page_title: gettext("Share an Account"), account: account, said: nil)
     |> put_form("", nil)
     |> load()}
  end

  @impl true
  def handle_event("share", %{"share" => %{"username" => username}}, socket) do
    %{current_user: user, account: account} = socket.assigns

    case Sharing.share(user, account.id, username) do
      {:ok, viewer} ->
        said = gettext("%{name} can see it now.", name: viewer.username)
        {:noreply, socket |> assign(:said, said) |> put_form("", nil) |> load()}

      {:error, error} ->
        {:noreply, socket |> assign(:said, nil) |> put_form(username, message(error)) |> load()}
    end
  end

  def handle_event("stop", %{"id" => id}, socket) do
    %{current_user: user, account: account, viewers: viewers} = socket.assigns
    Sharing.stop!(user, account.id, id)

    said =
      for %{id: ^id, username: name} <- viewers,
          do: gettext("%{name} can't see it any more.", name: name)

    {:noreply, socket |> assign(:said, List.first(said)) |> load()}
  end

  defp message(:empty), do: gettext("Fill this in")
  defp message(:self), do: gettext("This is your own username.")
  defp message(:already), do: gettext("You already share it with them.")

  defp message(:unknown) do
    gettext(
      "Spending doesn't know anyone of that name. Check the username they have on your Hub. If it is right, they must open Spending once before you can share with them."
    )
  end

  defp load(socket) do
    %{current_user: user, account: account} = socket.assigns
    assign(socket, :viewers, Sharing.viewers(user, account.id))
  end

  defp put_form(socket, username, error) do
    errors = if error, do: [username: {error, []}], else: []
    assign(socket, :form, to_form(%{"username" => username}, as: :share, errors: errors))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={gettext("Share %{name}", name: Account.name(@account))} class="form">
        <p>
          {gettext(
            "Whoever you share it with sees its balance and every Transaction in it, past ones too, with your names, Categories, tags and notes. They can't change anything, and it shows them none of your other Accounts."
          )}
        </p>
        <.form for={@form} id="share" phx-submit="share">
          <.input
            field={@form[:username]}
            label={gettext("Username of the one to share it with")}
            autocomplete="off"
            autocapitalize="none"
            spellcheck="false"
          />
          <div class="actions">
            <.button type="submit">{gettext("Share")}</.button>
            <.button navigate={~p"/accounts/#{@account}"}>{gettext("Back")}</.button>
          </div>
        </.form>
        <p role="status">{@said}</p>
      </.panel>
      <.panel title={gettext("Who can see it")} class="form">
        <p :if={@viewers == []}>{gettext("Only you.")}</p>
        <ul :if={@viewers != []} class="rows viewers" id="viewers">
          <li :for={viewer <- @viewers} :key={viewer.id} id={"viewer-#{viewer.id}"}>
            <b>{viewer.username}</b>
            <.button
              phx-click="stop"
              phx-value-id={viewer.id}
              aria-label={gettext("Stop sharing with %{name}", name: viewer.username)}
            >
              {gettext("Stop sharing")}
            </.button>
          </li>
        </ul>
      </.panel>
    </Layouts.app>
    """
  end
end
