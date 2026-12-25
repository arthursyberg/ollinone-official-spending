defmodule SpendingWeb.AccountChoicesLive do
  @moduledoc "The User's own name, kind and group for an Account."
  use SpendingWeb, :live_view
  alias Spending.{Access, Accounts}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_user
    account = Access.account!(user, id, :change)

    {:ok,
     socket
     |> assign(
       page_title: gettext("Change an Account"),
       account: account,
       groups: Accounts.groups(user)
     )
     |> put_form(Accounts.change_choices(account))}
  end

  @impl true
  def handle_event("change", %{"account" => params}, socket),
    do: {:noreply, put_form(socket, Accounts.change_choices(socket.assigns.account, params))}

  def handle_event("save", %{"account" => params}, socket) do
    %{current_user: user, account: account} = socket.assigns

    case Accounts.save_choices(user, account.id, params) do
      {:ok, account} -> {:noreply, push_navigate(socket, to: ~p"/accounts/#{account}")}
      {:error, changeset} -> {:noreply, put_form(socket, changeset)}
    end
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, id: "account"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={@page_title} class="form">
        <.form for={@form} phx-change="change" phx-submit="save">
          <.input
            field={@form[:chosen_name]}
            label={gettext("Name")}
            maxlength="100"
            autocomplete="off"
          />
          <.input
            field={@form[:chosen_kind]}
            type="select"
            label={gettext("Kind")}
            options={account_kinds()}
          />
          <.input
            field={@form[:group]}
            label={gettext("Group, if you want one")}
            maxlength="50"
            autocomplete="off"
            list="groups"
          />
          <.input
            :if={to_string(@form[:chosen_kind].value) == "loan"}
            field={@form[:interest_rate_text]}
            label={gettext("Interest rate, in percent a year")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input
            :if={to_string(@form[:chosen_kind].value) == "loan"}
            field={@form[:monthly_payment_text]}
            label={gettext("What you pay each month, or empty to go by your last payments")}
            inputmode="decimal"
            autocomplete="off"
          />
          <datalist id="groups">
            <option :for={group <- @groups} value={group}></option>
          </datalist>
          <div class="actions">
            <.button type="submit">{gettext("Save")}</.button>
            <.button navigate={~p"/accounts/#{@account}"}>{gettext("Cancel")}</.button>
            <.button class="delete" navigate={~p"/accounts/#{@account}/delete"}>
              {gettext("Delete")}
            </.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end
end
