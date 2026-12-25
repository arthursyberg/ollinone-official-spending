defmodule SpendingWeb.ShareLive do
  @moduledoc """
  Shares an Account or a Budget with Users its owner names, one at a time, and stops that.
  The route's action says which of the two.
  """
  use SpendingWeb, :live_view
  alias Spending.{Access, Account, Budgets, Sharing}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket |> assign(id: id, said: nil) |> start(socket.assigns) |> put_form("", nil) |> load()}
  end

  defp start(socket, %{live_action: :account, current_user: user}) do
    account = Access.account!(user, socket.assigns.id, :change)

    assign(socket,
      page_title: gettext("Share an Account"),
      page: :transactions,
      name: Account.name(account),
      back: ~p"/accounts/#{account}"
    )
  end

  defp start(socket, %{live_action: :budget, current_user: user}) do
    budget = Access.budget!(user, socket.assigns.id)

    assign(socket,
      page_title: gettext("Share a Budget"),
      page: :budgets,
      name: budget.name,
      back: ~p"/budgets"
    )
  end

  defp share(%{live_action: :account} = its, name),
    do: Sharing.share(its.current_user, its.id, name)

  defp share(%{live_action: :budget} = its, name),
    do: Budgets.share(its.current_user, its.id, name)

  defp stop!(%{live_action: :account} = its, viewer_id),
    do: Sharing.stop!(its.current_user, its.id, viewer_id)

  defp stop!(%{live_action: :budget} = its, viewer_id),
    do: Budgets.stop!(its.current_user, its.id, viewer_id)

  defp viewers(%{live_action: :account} = its), do: Sharing.viewers(its.current_user, its.id)
  defp viewers(%{live_action: :budget} = its), do: Budgets.members(its.current_user, its.id)

  @impl true
  def handle_event("share", %{"share" => %{"username" => username}}, socket) do
    case share(socket.assigns, username) do
      {:ok, viewer} ->
        said = gettext("%{name} can see it now.", name: viewer.username)
        {:noreply, socket |> assign(:said, said) |> put_form("", nil) |> load()}

      {:error, error} ->
        {:noreply, socket |> assign(:said, nil) |> put_form(username, message(error)) |> load()}
    end
  end

  def handle_event("stop", %{"id" => id}, socket) do
    stop!(socket.assigns, id)

    said =
      for %{id: ^id, username: name} <- socket.assigns.viewers,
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

  defp load(socket), do: assign(socket, :viewers, viewers(socket.assigns))

  defp put_form(socket, username, error) do
    errors = if error, do: [username: {error, []}], else: []
    assign(socket, :form, to_form(%{"username" => username}, as: :share, errors: errors))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={@page} title={@page_title}>
      <.panel title={gettext("Share %{name}", name: @name)} class="form">
        <p :if={@live_action == :account}>
          {gettext(
            "Whoever you share it with sees its balance and every Transaction in it, past ones too, with your names, Categories, tags and notes. They can't change anything, and it shows them none of your other Accounts."
          )}
        </p>
        <p :if={@live_action == :budget}>
          {gettext(
            "Whoever you share it with sees its limits and what was spent on each, also from Accounts that you don't share with them. They don't see any Transaction or which Accounts it covers, and can't change anything."
          )}
        </p>
        <p :if={@live_action == :budget}>
          {gettext(
            "Where only one purchase counts for a limit, that is what it cost. What you hide on a Transaction's page is left out of all they see."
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
            <.button navigate={@back}>{gettext("Back")}</.button>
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
