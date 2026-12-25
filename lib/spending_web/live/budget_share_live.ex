defmodule SpendingWeb.BudgetShareLive do
  @moduledoc "Shares a Budget with Users its owner names, one at a time, and stops that."
  use SpendingWeb, :live_view
  alias Spending.{Access, Budgets}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    budget = Access.budget!(socket.assigns.current_user, id)

    {:ok,
     socket
     |> assign(page_title: gettext("Share a Budget"), budget: budget, said: nil)
     |> put_form("", nil)
     |> load()}
  end

  @impl true
  def handle_event("share", %{"share" => %{"username" => username}}, socket) do
    %{current_user: user, budget: budget} = socket.assigns

    case Budgets.share(user, budget.id, username) do
      {:ok, viewer} ->
        said = gettext("%{name} can see it now.", name: viewer.username)
        {:noreply, socket |> assign(:said, said) |> put_form("", nil) |> load()}

      {:error, error} ->
        {:noreply, socket |> assign(:said, nil) |> put_form(username, message(error)) |> load()}
    end
  end

  def handle_event("stop", %{"id" => id}, socket) do
    %{current_user: user, budget: budget, viewers: viewers} = socket.assigns
    Budgets.stop!(user, budget.id, id)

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
    %{current_user: user, budget: budget} = socket.assigns
    assign(socket, :viewers, Budgets.members(user, budget.id))
  end

  defp put_form(socket, username, error) do
    errors = if error, do: [username: {error, []}], else: []
    assign(socket, :form, to_form(%{"username" => username}, as: :share, errors: errors))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:budgets} title={@page_title}>
      <.panel title={gettext("Share %{name}", name: @budget.name)} class="form">
        <p>
          {gettext(
            "Whoever you share it with sees its limits and what was spent on each, also from Accounts that you don't share with them. They don't see any Transaction or which Accounts it covers, and can't change anything."
          )}
        </p>
        <p>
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
            <.button navigate={~p"/budgets"}>{gettext("Back")}</.button>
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
