defmodule SpendingWeb.TransactionFormLive do
  @moduledoc """
  Adds a Transaction to a Manual Account, or changes or deletes one. Shows one
  from a bank, whose amount and date are locked, to rename and sort it. One in an
  Account that is shared with the User is only shown (`SpendingWeb.SharedTransaction`).
  """
  use SpendingWeb, :live_view

  alias Spending.{
    Access,
    Account,
    Accounts,
    Categories,
    Category,
    Edits,
    Money,
    Refunds,
    Transaction,
    TransactionEdit
  }

  alias SpendingWeb.SharedTransaction

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    user = socket.assigns.current_user

    {title, transaction} =
      case socket.assigns.live_action do
        :new ->
          {gettext("Add a Transaction"),
           Accounts.new_transaction!(user, id, SpendingWeb.Today.date(socket))}

        :edit ->
          transaction = Access.transaction!(user, id, :see)

          if Account.manual?(transaction.account) and Access.may_change?(user, transaction),
            do: {gettext("Change a Transaction"), transaction},
            else: {gettext("A Transaction"), transaction}
      end

    socket = assign(socket, page_title: title, transaction: transaction)

    if Access.may_change?(user, transaction),
      do: {:ok, socket |> load_categories() |> start_form(transaction)},
      else: {:ok, assign(socket, :links, SharedTransaction.links(user, transaction))}
  end

  # For whoever may change it, it is a form to fill in, which stays as it is. What was done
  # to its receipts is already kept.
  def refresh(%{assigns: %{links: _}} = socket) do
    %{current_user: user, transaction: %{id: id}} = socket.assigns
    transaction = Access.transaction!(user, id, :see)
    assign(socket, transaction: transaction, links: SharedTransaction.links(user, transaction))
  end

  def refresh(%{assigns: %{transaction: %{id: id}}} = socket) when id != nil do
    send_update(SpendingWeb.ReceiptsComponent, id: "receipts")
    socket
  end

  def refresh(socket), do: socket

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
    %{current_user: user, transaction: %{edit: edit} = transaction} = socket.assigns
    keep = if edit, do: [edit.category_id | Enum.map(edit.splits, & &1.category_id)], else: []
    keep = keep ++ Enum.map(transaction.splits_by_rule, & &1.category_id)

    assign(socket,
      categories: Categories.choices(user, keep),
      # What it has when its User chooses none
      automatic: automatic(user, transaction)
    )
  end

  defp automatic(user, transaction) do
    purchase = transaction.refund && Refunds.purchase(user, transaction)
    if purchase, do: Transaction.category(purchase), else: transaction.guessed_category
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, id: "transaction"))

  defp put_edit_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: :edit, id: "edit"))

  defp back(socket),
    do: push_navigate(socket, to: ~p"/accounts/#{socket.assigns.transaction.account}")

  # The choice to leave the Category to Spending, with the one it would have.
  defp leave_it(%Category{} = category),
    do: gettext("Let Spending choose: %{category}", category: Category.name(category))

  defp leave_it(nil), do: gettext("Let Spending choose")

  attr :transaction, Transaction, required: true

  defp review(assigns) do
    ~H"""
    <div :if={@transaction.id && :category in Transaction.to_review(@transaction)} class="review">
      <.to_review />
      <p>{gettext("Spending isn't sure of this Category. Choose one, and it learns from that.")}</p>
    </div>
    """
  end

  attr :transaction, Transaction, required: true

  defp hidden(assigns) do
    ~H"""
    <div :if={@transaction.id && Transaction.hidden(@transaction)} class="review" id="hidden">
      <.hidden_mark />
      <p>
        {if Transaction.hidden(@transaction) == :along,
          do:
            gettext(
              "Only you see this, as it may belong to one that you hid. To show it, say below that it is no refund and no Transfer. If its Account may be one you had before, answer that first."
            ),
          else:
            gettext(
              "Only you see this. It still counts in the Account's balance, which everyone you share it with sees."
            )}
      </p>
    </div>
    """
  end

  # Parts for other Categories, under the one that has what is left. What is wrong
  # is only `said` once the form was sent, though a row that is new has it already.
  attr :form, Phoenix.HTML.Form, required: true
  attr :categories, :list, required: true
  attr :amount, :any, required: true, doc: "nil while it can't be read"
  attr :currency, :string, required: true
  attr :said, :boolean, required: true

  defp splits(assigns) do
    parts = Ecto.Changeset.get_assoc(assigns.form.source, :splits, :struct)
    sum = Enum.reduce(parts, Decimal.new(0), &Decimal.add(&1.amount || 0, &2))
    left = assigns.amount && Decimal.sub(Decimal.abs(assigns.amount), sum)
    assigns = assign(assigns, some: parts != [], left: left)

    ~H"""
    <fieldset class="field splits">
      <legend>{gettext("Parts for other Categories")}</legend>
      <.inputs_for :let={split} field={@form[:splits]}>
        <div class="split">
          <input type="hidden" name={@form.name <> "[splits_sort][]"} value={split.index} />
          <.input
            field={said(split[:category_id], @said)}
            type="select"
            label={gettext("Category of part %{number}", number: split.index + 1)}
            options={[{gettext("Choose a Category"), ""} | @categories]}
          />
          <.input
            field={said(split[:amount_text], @said)}
            label={gettext("Amount of part %{number}", number: split.index + 1)}
            inputmode="decimal"
            autocomplete="off"
          />
          <.button
            name={@form.name <> "[splits_drop][]"}
            value={split.index}
            phx-click={JS.dispatch("change")}
            aria-label={gettext("Take away part %{number}", number: split.index + 1)}
          >
            {gettext("Take away")}
          </.button>
        </div>
      </.inputs_for>
      <input type="hidden" name={@form.name <> "[splits_drop][]"} />
      <p :if={@some && @left && !Decimal.negative?(@left)} class="left">
        {gettext("Left for the Category above: %{amount}", amount: Money.format(@left, @currency))}
      </p>
      <p :if={@left && Decimal.negative?(@left)} class="error" role="alert">
        {TransactionEdit.too_much()}
      </p>
      <.button
        name={@form.name <> "[splits_sort][]"}
        value="new"
        phx-click={JS.dispatch("change")}
      >
        {if @some, do: gettext("Split off another part"), else: gettext("Split it")}
      </.button>
    </fieldset>
    """
  end

  defp said(field, said), do: if(said, do: field, else: %{field | errors: []})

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
    <.input
      field={@form[:hidden]}
      type="radio"
      label={gettext("Who can see it")}
      options={[
        {gettext("Whoever you share the Account with"), "false"},
        {gettext("Only you"), "true"}
      ]}
    />
    """
  end

  # What it belongs with. A Credit is a refund or a Transfer, never both.
  attr :transaction, Transaction, required: true
  attr :current_user, Spending.User, required: true

  defp links(assigns) do
    ~H"""
    <.live_component
      module={SpendingWeb.ReceiptsComponent}
      id="receipts"
      current_user={@current_user}
      transaction={@transaction}
    />
    <.live_component
      module={SpendingWeb.TransferComponent}
      id="transferred"
      current_user={@current_user}
      transaction={@transaction}
    />
    <.live_component
      :if={@transaction.transfer == nil or Decimal.negative?(@transaction.amount)}
      module={SpendingWeb.RefundComponent}
      id="refunded"
      current_user={@current_user}
      transaction={@transaction}
    />
    """
  end

  @impl true
  def render(%{links: _} = assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <SharedTransaction.panel_of transaction={@transaction} links={@links} />
    </Layouts.app>
    """
  end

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
        <.hidden transaction={@transaction} />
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
            options={[{leave_it(@automatic), ""} | @categories]}
          />
          <.splits
            form={@form}
            categories={@categories}
            amount={@transaction.amount}
            currency={@transaction.account.currency}
            said={@form.source.action != nil}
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
      <.links transaction={@transaction} current_user={@current_user} />
    </Layouts.app>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={@page_title}>
      <.panel title={Account.name(@transaction.account)} class="form">
        <.review transaction={@transaction} />
        <.hidden transaction={@transaction} />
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
              options={[{leave_it(@automatic), ""} | @categories]}
            />
            <.splits
              form={edit}
              categories={@categories}
              amount={Ecto.Changeset.get_field(@form.source, :amount)}
              currency={@transaction.account.currency}
              said={@form.source.action != nil}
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
              data-confirm={
                gettext(
                  "Delete this Transaction? You can undo it on the Transactions page, until you change something else."
                )
              }
            >
              {gettext("Delete")}
            </.button>
          </div>
        </.form>
      </.panel>
      <.links :if={@transaction.id} transaction={@transaction} current_user={@current_user} />
    </Layouts.app>
    """
  end
end
