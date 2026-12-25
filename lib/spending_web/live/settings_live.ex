defmodule SpendingWeb.SettingsLive do
  @moduledoc "What a User sets for themselves: their time zone and the day their month starts."
  use SpendingWeb, :live_view
  alias Spending.{Month, TimeZone}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("Settings"), saved: false) |> put_form([])}

  @impl true
  def handle_event("save", %{"settings" => params}, socket) do
    wrong = {gettext("Choose one from the list"), []}

    with {_, {:ok, day}} <- {:month_start, Month.read_day(params["month_start"])},
         {_, {:ok, user}} <-
           {:time_zone, TimeZone.change(socket.assigns.current_user, params["time_zone"])} do
      user = Month.change!(user, day)
      {:noreply, socket |> assign(current_user: user, saved: true) |> put_form([])}
    else
      {field, :error} ->
        {:noreply, socket |> assign(:saved, false) |> put_form([{field, wrong}])}
    end
  end

  defp put_form(socket, errors) do
    user = socket.assigns.current_user
    zone = TimeZone.of(user)
    values = %{"time_zone" => zone, "month_start" => user.month_start}
    form = to_form(values, as: :settings, errors: errors)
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
          <.input
            field={@form[:month_start]}
            type="select"
            label={gettext("Day your month starts")}
            options={Month.days()}
          />
          <p>
            {gettext(
              "Choose your payday, for one. In a month that is too short to have that day, it is the last day."
            )}
          </p>
          <div class="actions"><.button type="submit">{gettext("Save")}</.button></div>
          <p role="status">{if @saved, do: gettext("Saved.")}</p>
        </.form>
      </.panel>
      <.panel title={gettext("Alerts")} class="form">
        <p>{gettext("Spending tells you when something about your money needs a look.")}</p>
        <.button navigate={~p"/alerts"}>{gettext("Choose your Alerts")}</.button>
      </.panel>
    </Layouts.app>
    """
  end
end
