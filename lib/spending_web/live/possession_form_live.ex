defmodule SpendingWeb.PossessionFormLive do
  @moduledoc "Adds a Possession."
  use SpendingWeb, :live_view
  alias Spending.{Money, Possessions}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, gettext("Add a Possession"))
     |> put_form(Possessions.change_new(socket.assigns.current_user))}
  end

  @impl true
  def handle_event("change", %{"possession" => params}, socket),
    do: {:noreply, put_form(socket, Possessions.change_new(socket.assigns.current_user, params))}

  def handle_event("save", %{"possession" => params}, socket) do
    case Possessions.create(socket.assigns.current_user, params) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/net-worth")}
      {:error, changeset} -> {:noreply, put_form(socket, changeset)}
    end
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, id: "possession"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:net_worth} title={@page_title}>
      <.panel title={gettext("Something you own")} class="form">
        <.form for={@form} phx-change="change" phx-submit="save">
          <.input
            field={@form[:name]}
            label={gettext("Name, such as Home")}
            maxlength="100"
            autocomplete="off"
          />
          <.input
            field={@form[:currency]}
            type="select"
            label={gettext("Currency")}
            options={Money.currencies()}
          />
          <.input
            field={@form[:amount_text]}
            label={gettext("What it is worth")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input field={@form[:date]} type="date" label={gettext("Since")} />
          <div class="actions">
            <.button type="submit">{gettext("Add")}</.button>
            <.button navigate={~p"/net-worth"}>{gettext("Cancel")}</.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end
end
