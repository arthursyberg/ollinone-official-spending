defmodule SpendingWeb.TransactionFormLive do
  @moduledoc """
  Adds a Transaction to a Manual Account, or changes or deletes one. Shows one
  from a bank, whose amount and date are locked.
  """
  use SpendingWeb, :live_view
  alias Spending.{Access, Account, Accounts, Categories}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_user

    {title, transaction} =
      case socket.assigns.live_action do
        :new ->
          {gettext("Add a Transaction"),
           Accounts.new_transaction!(user, id, SpendingWeb.Today.date(socket))}

        :edit ->
          transaction = Access.transaction!(user, id, :change)

          if Account.manual?(transaction.account),
            do: {gettext("Change a Transaction"), transaction},
            else: {gettext("A Transaction"), transaction}
      end

    {:ok,
     socket
     |> assign(page_title: title, transaction: transaction)
     |> load_categories()
     |> put_form(Accounts.change_transaction(transaction))}
  end

  @impl true
  def handle_event("change", %{"transaction" => params}, socket) do
    {:noreply, put_form(socket, Accounts.change_transaction(socket.assigns.transaction, params))}
  end

  def handle_event("save", %{"transaction" => params}, socket) do
    %{current_user: user, transaction: transaction} = socket.assigns

    case Accounts.save_transaction(user, transaction, params) do
      {:ok, _} -> {:noreply, back(socket)}
      {:error, changeset} -> {:noreply, socket |> load_categories() |> put_form(changeset)}
    end
  end

  def handle_event("delete", _params, socket) do
    Accounts.delete_transaction!(socket.assigns.current_user, socket.assigns.transaction.id)
    {:noreply, back(socket)}
  end

  defp load_categories(socket) do
    %{current_user: user, transaction: %{edit: edit}} = socket.assigns
    assign(socket, :categories, Categories.choices(user, edit && edit.category_id))
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, id: "transaction"))

  defp back(socket),
    do: push_navigate(socket, to: ~p"/accounts/#{socket.assigns.transaction.account}")

  @impl true
  def render(%{transaction: %{source_id: "" <> _}} = assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={Spending.Account.name(@transaction.account)} class="form">
        <p><b>{@transaction.description}</b></p>
        <.amount
          class="balance"
          value={@transaction.amount}
          currency={@transaction.account.currency}
          signed
        />
        <p>{day(@transaction.date)}</p>
        <p :if={@transaction.pending}>{gettext("Pending: your bank hasn't settled it yet.")}</p>
        <p>{gettext("This is what your bank says, so it can't be changed.")}</p>
        <.button navigate={~p"/accounts/#{@transaction.account}"}>{gettext("Back")}</.button>
      </.panel>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={Spending.Account.name(@transaction.account)} class="form">
        <.form for={@form} phx-change="change" phx-submit="save">
          <.input
            field={@form[:description]}
            label={gettext("What it was")}
            maxlength="200"
            autocomplete="off"
          />
          <.input
            field={@form[:direction]}
            type="radio"
            label={gettext("Which way the money went")}
            options={[{gettext("Out"), "debit"}, {gettext("In"), "credit"}]}
          />
          <.input
            field={@form[:amount_text]}
            label={gettext("Amount in %{currency}", currency: @transaction.account.currency)}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input field={@form[:date]} type="date" label={gettext("Date")} />
          <.inputs_for :let={edit} field={@form[:edit]}>
            <.input
              field={edit[:category_id]}
              type="select"
              label={gettext("Category")}
              options={[{gettext("None yet"), ""} | @categories]}
            />
          </.inputs_for>
          <div class="actions">
            <.button type="submit">{gettext("Save")}</.button>
            <.button navigate={~p"/accounts/#{@transaction.account}"}>{gettext("Cancel")}</.button>
            <.button
              :if={@transaction.id}
              class="delete"
              phx-click="delete"
              data-confirm={gettext("Delete this Transaction? This can't be undone.")}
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
