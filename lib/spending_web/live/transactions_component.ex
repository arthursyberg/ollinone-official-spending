defmodule SpendingWeb.TransactionsComponent do
  @moduledoc """
  A User's Transactions, those in one `account` or those of a `selection` of `Spending.Totals`, to open, to change many at
  once, and to undo the last change. `none` says that there are none. The page is sent `:transactions_changed`
  after either, for what else it shows. It loads again whenever the page draws it anew, or
  sends it an update, and what is selected stays so while it is there.
  """
  use SpendingWeb, :live_component
  alias Spending.{Accounts, Categories, Edits, Transaction}

  @step 100

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(
       account: nil,
       selection: nil,
       limit: @step,
       selected: MapSet.new(),
       said: nil
     )
     |> put_form(Edits.change_many())}
  end

  @impl true
  def update(assigns, socket) do
    before = socket.assigns.selection
    socket = assign(socket, assigns)
    # Nothing is changed that is no longer shown.
    socket =
      if socket.assigns.selection == before,
        do: socket,
        else: socket |> assign(limit: @step) |> select([])

    {:ok, load(socket)}
  end

  @impl true
  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:limit, &(&1 + @step)) |> load()}

  def handle_event("select", params, socket) do
    socket = select(socket, List.wrap(params["ids"]))
    if bulk = params["bulk"], do: {:noreply, put_form(socket, bulk)}, else: {:noreply, socket}
  end

  def handle_event("select_all", _params, socket),
    do: {:noreply, select(socket, socket.assigns.transactions |> own() |> Enum.map(& &1.id))}

  def handle_event("select_none", _params, socket), do: {:noreply, select(socket, [])}

  def handle_event("save", params, socket) do
    %{current_user: user, selected: selected} = socket.assigns

    case Edits.save_many(user, MapSet.to_list(selected), params["bulk"] || %{}) do
      {:ok, count} ->
        said = ngettext("1 Transaction changed.", "%{count} Transactions changed.", count)

        {:noreply,
         socket |> select([]) |> put_form(Edits.change_many()) |> assign(said: said) |> changed()}

      {:error, changeset} ->
        {:noreply, put_form(socket, changeset)}
    end
  end

  def handle_event("confirm", _params, socket) do
    %{current_user: user, selected: selected} = socket.assigns
    {:ok, count} = Edits.confirm(user, MapSet.to_list(selected))
    said = ngettext("1 Category kept.", "%{count} Categories kept.", count)
    {:noreply, socket |> select([]) |> assign(said: said) |> changed()}
  end

  def handle_event("undo", _params, socket) do
    count = Edits.undo(socket.assigns.current_user)
    said = if count > 0, do: gettext("Undone."), else: gettext("There is nothing to undo.")
    {:noreply, socket |> assign(said: said) |> changed()}
  end

  # Those that aren't in an Account of somebody else's
  defp own(transactions), do: Enum.reject(transactions, & &1.account.shared_by)

  defp select(socket, ids) do
    had = socket.assigns.selected
    selected = MapSet.new(ids)

    socket =
      if Enum.empty?(had) and not Enum.empty?(selected),
        do: assign(socket, :categories, Categories.choices(socket.assigns.current_user)),
        else: socket

    assign(socket, selected: selected, said: nil)
  end

  defp put_form(socket, %Ecto.Changeset{} = changeset),
    do: assign(socket, :form, to_form(changeset, as: :bulk, id: "bulk"))

  # What is wrong is said once they are to be changed.
  defp put_form(socket, params), do: put_form(socket, Edits.change_many(params))

  defp changed(socket) do
    send(self(), :transactions_changed)
    load(socket)
  end

  defp load(socket) do
    %{current_user: user, limit: limit, selected: selected} = socket.assigns
    {transactions, more} = list(socket, limit)
    lost = Enum.reduce(transactions, selected, &MapSet.delete(&2, &1.id))

    # New ones may have moved those that are selected further down.
    if more and not Enum.empty?(lost) and match?({[_ | _], _}, list(socket, 1, lost)) do
      socket |> assign(:limit, limit * 2) |> load()
    else
      assign(socket,
        transactions: transactions,
        more: more,
        selected: MapSet.difference(selected, lost),
        last: Edits.last(user)
      )
    end
  end

  defp undo(%{what: :added, name: name}), do: gettext("Undo adding %{name}", name: name)
  defp undo(%{what: :deleted, name: name}), do: gettext("Undo deleting %{name}", name: name)
  defp undo(%{count: 1, name: name}), do: gettext("Undo the change to %{name}", name: name)

  defp undo(%{count: count}),
    do: gettext("Undo the change to %{count} Transactions", count: count)

  defp list(socket, limit, ids \\ nil) do
    %{current_user: user, account: account, selection: selection} = socket.assigns
    opts = [account: account, selection: selection, ids: ids && MapSet.to_list(ids)]
    Accounts.list_transactions(user, limit, opts)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="transactions">
      <p :if={@transactions == []}>{@none}</p>
      <div class="actions">
        <.button
          :if={own(@transactions) != []}
          phx-click="select_all"
          phx-target={@myself}
        >
          {gettext("Select all shown")}
        </.button>
        <.button
          :if={@last}
          id="undo"
          class="long"
          data-shortcut="u"
          phx-click="undo"
          phx-target={@myself}
        >
          {undo(@last)}
        </.button>
        <p role="status">{@said}</p>
      </div>
      <.form
        :if={@transactions != []}
        for={@form}
        id="bulk"
        phx-change="select"
        phx-submit="save"
        phx-target={@myself}
      >
        <fieldset :if={!Enum.empty?(@selected)} class="bulk">
          <legend>
            {ngettext(
              "Change 1 Transaction",
              "Change %{count} Transactions",
              MapSet.size(@selected)
            )}
          </legend>
          <.input
            field={@form[:category_id]}
            type="select"
            label={gettext("Category")}
            options={[
              {gettext("As it is"), ""},
              {gettext("Let Spending choose"), "none"} | @categories
            ]}
          />
          <.input
            field={@form[:name]}
            label={gettext("New name")}
            maxlength="200"
            autocomplete="off"
          />
          <.input
            field={@form[:add_tags]}
            label={gettext("Add tags, with commas between")}
            autocomplete="off"
          />
          <.input
            field={@form[:remove_tags]}
            label={gettext("Take tags away")}
            autocomplete="off"
          />
          <div class="actions">
            <.button type="submit">{gettext("Change them")}</.button>
            <.button
              :if={
                Enum.any?(
                  @transactions,
                  &(&1.id in @selected and :category in Transaction.to_review(&1))
                )
              }
              phx-click="confirm"
              phx-target={@myself}
            >
              {gettext("Their Categories are right")}
            </.button>
            <.button phx-click="select_none" phx-target={@myself}>{gettext("Select none")}</.button>
          </div>
        </fieldset>
        <.transaction_list
          transactions={@transactions}
          more={@more}
          show_account={@account == nil}
          selected={@selected}
          target={@myself}
        />
      </.form>
    </div>
    """
  end
end
