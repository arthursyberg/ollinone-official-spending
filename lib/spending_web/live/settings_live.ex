defmodule SpendingWeb.SettingsLive do
  @moduledoc "What a User sets for themselves: their time zone."
  use SpendingWeb, :live_view
  alias Spending.TimeZone

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("Settings"), saved: false) |> put_form([])}

  @impl true
  def handle_event("save", %{"settings" => params}, socket) do
    case TimeZone.change(socket.assigns.current_user, params["time_zone"]) do
      {:ok, user} ->
        {:noreply, socket |> assign(current_user: user, saved: true) |> put_form([])}

      :error ->
        errors = [time_zone: {gettext("Choose one from the list"), []}]
        {:noreply, socket |> assign(:saved, false) |> put_form(errors)}
    end
  end

  defp put_form(socket, errors) do
    zone = TimeZone.of(socket.assigns.current_user)
    form = to_form(%{"time_zone" => zone}, as: :settings, errors: errors)
    # The Admin's default may be a name that isn't offered.
    assign(socket, form: form, zones: Enum.uniq([zone | TimeZone.choices()]))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:settings} title={gettext("Settings")}>
      <.panel title={gettext("Settings")} class="form">
        <.form for={@form} id="settings" phx-submit="save">
          <.input
            field={@form[:time_zone]}
            type="select"
            label={gettext("Time zone")}
            options={@zones}
          />
          <p>
            {gettext(
              "It decides which day it is, and which day a Transaction from your bank belongs to."
            )}
          </p>
          <div class="actions"><.button type="submit">{gettext("Save")}</.button></div>
          <p role="status">{if @saved, do: gettext("Saved.")}</p>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end
end
