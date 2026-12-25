defmodule SpendingWeb.PossessionLive do
  @moduledoc "One Possession: what it is worth now and was before, and its name."
  use SpendingWeb, :live_view
  alias Spending.Possessions

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    possession = Possessions.get!(socket.assigns.current_user, id)
    {:ok, show(socket, possession)}
  end

  @impl true
  def handle_event("change-value", %{"value" => params}, socket) do
    %{current_user: user, possession: possession} = socket.assigns
    {:noreply, put_value(socket, Possessions.change_value(user, possession, params))}
  end

  def handle_event("add-value", %{"value" => params}, socket) do
    case Possessions.add_value(socket.assigns.current_user, socket.assigns.possession.id, params) do
      {:ok, _} -> {:noreply, reload(socket)}
      {:error, changeset} -> {:noreply, put_value(socket, changeset)}
    end
  end

  def handle_event("remove-value", %{"id" => id}, socket) do
    Possessions.remove_value(socket.assigns.current_user, socket.assigns.possession.id, id)
    {:noreply, reload(socket)}
  end

  def handle_event("change-name", %{"possession" => params}, socket),
    do: {:noreply, put_name(socket, Possessions.change_name(socket.assigns.possession, params))}

  def handle_event("rename", %{"possession" => params}, socket) do
    case Possessions.rename(socket.assigns.current_user, socket.assigns.possession.id, params) do
      {:ok, _} -> {:noreply, reload(socket)}
      {:error, changeset} -> {:noreply, put_name(socket, changeset)}
    end
  end

  def handle_event("delete", _params, socket) do
    Possessions.delete!(socket.assigns.current_user, socket.assigns.possession.id)
    {:noreply, push_navigate(socket, to: ~p"/net-worth")}
  end

  defp reload(socket) do
    %{current_user: user, possession: possession} = socket.assigns
    show(socket, Possessions.get!(user, possession.id))
  end

  defp show(socket, possession) do
    socket
    |> assign(possession: possession, page_title: possession.name)
    |> put_value(Possessions.change_value(socket.assigns.current_user, possession))
    |> put_name(Possessions.change_name(possession))
  end

  defp put_value(socket, changeset),
    do: assign(socket, :value, to_form(changeset, id: "value", as: "value"))

  defp put_name(socket, changeset),
    do: assign(socket, :name, to_form(changeset, id: "possession"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:net_worth} title={@possession.name}>
      <.panel title={@possession.name} class="form">
        <p id="worth" class="balance">
          <.amount value={@possession.amount} currency={@possession.currency} />
        </p>
        <.form for={@value} phx-change="change-value" phx-submit="add-value">
          <.input
            field={@value[:amount_text]}
            label={gettext("What it is worth now (0 if you no longer have it)")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input field={@value[:date]} type="date" label={gettext("Since")} />
          <div class="actions">
            <.button type="submit">{gettext("Update")}</.button>
          </div>
        </.form>
      </.panel>
      <.panel title={gettext("What it was worth")} class="form">
        <ul id="values" class="rows values">
          <li :for={value <- @possession.values} :key={value.id} id={"value-#{value.id}"}>
            <span>{gettext("Since %{day}", day: day(value.date))}</span>
            <.amount value={value.amount} currency={@possession.currency} />
            <.button
              :if={match?([_, _ | _], @possession.values)}
              phx-click="remove-value"
              phx-value-id={value.id}
              aria-label={gettext("Remove the value since %{day}", day: day(value.date))}
            >
              {gettext("Remove")}
            </.button>
          </li>
        </ul>
      </.panel>
      <.panel title={gettext("Change it")} class="form">
        <.form for={@name} phx-change="change-name" phx-submit="rename">
          <.input field={@name[:name]} label={gettext("Name")} maxlength="100" autocomplete="off" />
          <div class="actions">
            <.button type="submit">{gettext("Save")}</.button>
            <.button
              class="delete"
              phx-click="delete"
              data-confirm={gettext("Delete this and all its values? This can't be undone.")}
            >
              {gettext("Delete")}
            </.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end
end
