defmodule SpendingWeb.AlertsLive do
  @moduledoc "All of a User's Alerts, and which ones they want."
  use SpendingWeb, :live_view
  alias Spending.{AlertSettings, Alerts, Money}
  alias SpendingWeb.Alerts, as: Words

  @impl true
  def mount(_params, _session, socket) do
    user = socket.assigns.current_user
    if connected?(socket), do: Alerts.subscribe(user)

    {:ok,
     socket
     |> assign(
       page_title: gettext("Alerts"),
       currencies: Alerts.currencies(user),
       dismissed: false,
       saved: false
     )
     |> put_form(Alerts.change(user))
     |> load()}
  end

  @impl true
  def handle_event("dismiss", %{"id" => id}, socket) do
    Alerts.dismiss(socket.assigns.current_user, id)
    {:noreply, socket |> assign(dismissed: true, saved: false) |> load()}
  end

  def handle_event("save", %{"alerts" => params}, socket) do
    user = socket.assigns.current_user

    case Alerts.save(user, params) do
      {:ok, _} ->
        {:noreply,
         socket
         |> assign(dismissed: false, saved: true)
         |> put_form(Alerts.change(user))
         |> load()}

      {:error, changeset} ->
        {:noreply, socket |> assign(:saved, false) |> put_form(changeset)}
    end
  end

  @impl true
  def handle_info(:alerts_checked, socket), do: {:noreply, load(socket)}

  def refresh(socket), do: load(socket)

  defp load(socket), do: assign(socket, :alerts, Alerts.check(socket.assigns.current_user))

  defp put_form(socket, changeset) do
    wrong =
      for {:amounts, {message, opts}} <- changeset.errors,
          into: %{},
          do: {{opts[:kind], opts[:currency]}, message}

    form = to_form(changeset, as: :alerts)
    on = Ecto.Changeset.get_field(changeset, :on) || []
    assign(socket, form: form, wrong: wrong, on: on)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:alerts} title={@page_title}>
      <.panel title={gettext("Your Alerts")}>
        <p :if={@alerts == []}>{gettext("Nothing needs your attention.")}</p>
        <ul :if={@alerts != []} class="rows" id="alerts">
          <li :for={alert <- @alerts} :key={alert.id} id={"alert-#{alert.id}"} data-kind={alert.kind}>
            <.link navigate={Words.path(alert)}>
              <span>
                <b>{Words.text(alert)}</b>
                <small>{Words.kind(alert.kind)}</small>
              </span>
            </.link>
            <.button
              :if={alert.kind != :connection}
              phx-click="dismiss"
              phx-value-id={alert.id}
              aria-label={gettext("Dismiss: %{alert}", alert: Words.text(alert))}
            >
              {gettext("Dismiss")}
            </.button>
          </li>
        </ul>
        <p role="status">{if @dismissed, do: gettext("Dismissed.")}</p>
      </.panel>
      <.panel title={gettext("What to tell you about")} class="form">
        <p>
          {gettext(
            "You are always told about broken connections, as your numbers may then be old. The rest is up to you."
          )}
        </p>
        <.form for={@form} id="alert-settings" phx-submit="save">
          <fieldset class="field">
            <legend>{gettext("Alerts you want")}</legend>
            <input type="hidden" name="alerts[on][]" value="" />
            <div class="choices many">
              <label :for={kind <- AlertSettings.kinds()}>
                <input
                  type="checkbox"
                  id={"alert-#{kind}"}
                  name="alerts[on][]"
                  value={kind}
                  checked={"#{kind}" in @on}
                />
                <span>{Words.kind(kind)}</span>
              </label>
            </div>
          </fieldset>
          <.input
            field={@form[:budget_percent]}
            label={gettext("How much of a Budget's limit is nearly all, in percent")}
            inputmode="numeric"
          />
          <.input
            field={@form[:bill_days]}
            label={gettext("How many days before a bill is due")}
            inputmode="numeric"
          />
          <%= for currency <- @currencies do %>
            <.limit
              kind={:large}
              label={
                gettext("Large is from this amount on, in %{currency}",
                  currency: Money.name(currency)
                )
              }
              currency={currency}
              form={@form}
              wrong={@wrong}
            />
            <.limit
              kind={:low}
              label={
                gettext("Low is below this amount, in %{currency}", currency: Money.name(currency))
              }
              currency={currency}
              form={@form}
              wrong={@wrong}
            />
          <% end %>
          <p>
            {gettext(
              "Without an amount there are no Alerts for it. Low balances are only about your own checking and savings Accounts."
            )}
          </p>
          <div class="actions"><.button type="submit">{gettext("Save")}</.button></div>
          <p role="status">{if @saved, do: gettext("Saved.")}</p>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end

  attr :kind, :atom, required: true
  attr :label, :string, required: true
  attr :currency, :string, required: true
  attr :form, :any, required: true
  attr :wrong, :map, required: true

  defp limit(assigns) do
    assigns =
      assign(assigns,
        id: "#{assigns.kind}-#{Money.name(assigns.currency)}",
        value: (assigns.form[:amounts].value || %{})["#{assigns.kind}"][assigns.currency],
        error: assigns.wrong[{assigns.kind, assigns.currency}]
      )

    ~H"""
    <div class="field">
      <label for={@id}>{@label}</label>
      <input
        type="text"
        id={@id}
        name={"alerts[amounts][#{@kind}][#{@currency}]"}
        value={@value}
        inputmode="decimal"
        autocomplete="off"
        aria-invalid={@error && "true"}
        aria-describedby={@error && @id <> "-error"}
      />
      <p :if={@error} id={@id <> "-error"} class="error">{@error}</p>
    </div>
    """
  end
end
