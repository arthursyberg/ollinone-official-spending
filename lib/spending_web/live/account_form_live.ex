defmodule SpendingWeb.AccountFormLive do
  @moduledoc "Adds a Manual Account."
  use SpendingWeb, :live_view
  alias Spending.{Accounts, Money}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Add an Account"),
       form: to_form(Accounts.change_new(), id: "account")
     )}
  end

  @impl true
  def handle_event("change", %{"account" => params}, socket),
    do: {:noreply, assign(socket, :form, to_form(Accounts.change_new(params), id: "account"))}

  def handle_event("save", %{"account" => params}, socket) do
    case Accounts.create(socket.assigns.current_user, params) do
      {:ok, account} -> {:noreply, push_navigate(socket, to: ~p"/accounts/#{account}")}
      {:error, changeset} -> {:noreply, assign(socket, :form, to_form(changeset, id: "account"))}
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={gettext("Add an Account")}>
      <.panel title={gettext("An Account you keep by hand")} class="form">
        <.form for={@form} phx-change="change" phx-submit="save">
          <.input field={@form[:name]} label={gettext("Name")} maxlength="100" autocomplete="off" />
          <.input
            field={@form[:chosen_kind]}
            type="select"
            label={gettext("Kind")}
            options={account_kinds()}
          />
          <.input
            field={@form[:currency]}
            type="select"
            label={gettext("Currency")}
            options={Money.currencies()}
          />
          <.input
            field={@form[:starting_balance_text]}
            label={gettext("What is in it now (below zero if you owe it)")}
            inputmode="text"
            autocomplete="off"
          />
          <div class="actions">
            <.button type="submit">{gettext("Add")}</.button>
            <.button navigate={~p"/transactions"}>{gettext("Cancel")}</.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end
end
