defmodule SpendingWeb.TransactionFormLive do
  @moduledoc """
  Adds a Transaction to a Manual Account, or changes or deletes one. Shows one
  from a bank, whose amount and date are locked, to rename and sort it.
  """
  use SpendingWeb, :live_view
  alias Spending.{Access, Account, Accounts, Categories, Category, Edits, Transaction}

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
     |> start_form(transaction)}
  end

  defp start_form(socket, transaction) do
    if Account.manual?(transaction.account) do
      put_form(socket, Accounts.change_transaction(transaction))
    else
      named = Edits.count_named(socket.assigns.current_user, Transaction.name(transaction))
      socket |> assign(:named, named) |> put_edit_form(Edits.change(transaction))
    end
  end

  @impl true
  def handle_event("change_edit", %{"edit" => params}, socket),
    do: {:noreply, put_edit_form(socket, Edits.change(socket.assigns.transaction, params))}

  def handle_event("save_edit", %{"edit" => params}, socket) do
    %{current_user: user, transaction: transaction} = socket.assigns

    case Edits.save(user, transaction.id, params) do
      {:ok, _} -> {:noreply, back(socket)}
      {:error, changeset} -> {:noreply, socket |> load_categories() |> put_edit_form(changeset)}
    end
  end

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

  @impl true
  def handle_info({:answered, id}, socket),
    do: {:noreply, push_navigate(socket, to: ~p"/transactions/#{id}")}

  defp load_categories(socket) do
    %{current_user: user, transaction: %{edit: edit}} = socket.assigns
    assign(socket, :categories, Categories.choices(user, edit && edit.category_id))
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, id: "transaction"))

  defp put_edit_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: :edit, id: "edit"))

  defp back(socket),
    do: push_navigate(socket, to: ~p"/accounts/#{socket.assigns.transaction.account}")

  # The choice to leave the Category to Spending, with what it guessed.
  defp automatic(%{guessed_category: %Category{} = category}),
    do: gettext("Let Spending choose: %{category}", category: Category.name(category))

  defp automatic(_), do: gettext("Let Spending choose")

  attr :transaction, Transaction, required: true

  defp review(assigns) do
    ~H"""
    <div :if={@transaction.id && :category in Transaction.to_review(@transaction)} class="review">
      <.to_review />
      <p>{gettext("Spending isn't sure of this Category. Choose one, and it learns from that.")}</p>
    </div>
    """
  end

  # Together under the Category, in both forms.
  attr :form, Phoenix.HTML.Form, required: true

  defp tags_and_note(assigns) do
    ~H"""
    <.input
      field={@form[:tags_text]}
      label={gettext("Tags, with commas between")}
      autocomplete="off"
    />
    <.input field={@form[:note]} type="textarea" label={gettext("Note")} maxlength="2000" />
    """
  end

  @impl true
  def render(%{transaction: %{source_id: "" <> _}} = assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.live_component
        module={SpendingWeb.DuplicatesComponent}
        id="duplicates"
        current_user={@current_user}
        transaction={@transaction.id}
      />
      <.panel title={Transaction.name(@transaction)} class="form">
        <.review transaction={@transaction} />
        <.form for={@form} phx-change="change_edit" phx-submit="save_edit">
          <.input field={@form[:name]} label={gettext("Name")} maxlength="200" autocomplete="off" />
          <.input
            :if={@named > 1}
            field={@form[:all]}
            type="radio"
            label={gettext("Which ones get this name")}
            options={[
              {gettext("Only this one"), "false"},
              {gettext("All %{count} with the same name", count: @named), "true"}
            ]}
          />
          <.input
            field={@form[:category_id]}
            type="select"
            label={gettext("Category")}
            options={[{automatic(@transaction), ""} | @categories]}
          />
          <.tags_and_note form={@form} />
          <div class="actions">
            <.button type="submit">{gettext("Save")}</.button>
            <.button navigate={~p"/accounts/#{@transaction.account}"}>{gettext("Back")}</.button>
          </div>
        </.form>
      </.panel>
      <.panel title={gettext("What your bank says")} class="form" id="bank">
        <p><b>{@transaction.description}</b></p>
        <.amount
          class="balance"
          value={@transaction.amount}
          currency={@transaction.account.currency}
          signed
        />
        <p>{day(@transaction.date)}, {Account.name(@transaction.account)}</p>
        <p :if={@transaction.pending}>{gettext("Pending: your bank hasn't settled it yet.")}</p>
        <p>{gettext("This can't be changed.")}</p>
      </.panel>
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={Account.name(@transaction.account)} class="form">
        <.review transaction={@transaction} />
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
              options={[{automatic(@transaction), ""} | @categories]}
            />
            <.tags_and_note form={edit} />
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
