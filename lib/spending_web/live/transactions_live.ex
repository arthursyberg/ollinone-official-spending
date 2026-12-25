defmodule SpendingWeb.TransactionsLive do
  @moduledoc """
  Every Transaction in every Account, in one list, or those that are searched for or
  behind a total. Both are a `SpendingWeb.Selection` in the address, which the form
  shows and changes, and which can be saved.
  """
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Categories, Money, SavedFilters, Totals}
  alias SpendingWeb.{Net, Selection}

  # What is there only after "More filters"
  @more ~w(from to account category merchant tag least most way moved everyday currency review)

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: gettext("Transactions"),
       more: false,
       choices: nil,
       said: nil,
       accounts: Accounts.list(socket.assigns.current_user),
       filters: SavedFilters.list(socket.assigns.current_user)
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    %{current_user: user, accounts: accounts} = socket.assigns
    changeset = Selection.change(params, accounts)
    selection = Selection.read(user, changeset)
    address = Selection.address(params)

    {:noreply,
     socket
     |> assign(selection: selection, address: address, said: nil)
     |> put_form(changeset)
     |> put_saved()
     |> update(:more, &(&1 or Enum.any?(@more, fn name -> address[name] not in [nil, "all"] end)))
     |> put_choices()
     |> put_totals()}
  end

  @impl true
  def handle_event("search", %{"filter" => params}, socket) do
    # Fields that aren't shown stay as they are. A search starts in all Accounts.
    before = socket.assigns.address
    before = if before == %{}, do: %{"account" => "all"}, else: before
    params = Map.merge(before, Selection.typed(params))
    changeset = Selection.change(params, socket.assigns.accounts)
    address = Selection.address(params)

    cond do
      not changeset.valid? ->
        {:noreply, put_form(socket, changeset)}

      address == socket.assigns.address ->
        {:noreply, put_form(socket, changeset)}

      true ->
        # Back leads to what was there before the search, not to each letter of it.
        {:noreply,
         push_patch(socket,
           to: Selection.to_path(address),
           replace: socket.assigns.address != %{}
         )}
    end
  end

  def handle_event("more", _params, socket),
    do: {:noreply, socket |> assign(:more, true) |> put_choices()}

  def handle_event("save_filter", %{"saved" => params}, socket) do
    %{current_user: user, address: address} = socket.assigns

    case SavedFilters.save(user, address, params) do
      {:ok, _} ->
        {:noreply, socket |> put_filters() |> assign(said: gettext("Saved."))}

      {:error, changeset} ->
        {:noreply, assign(socket, :saved, to_form(changeset, as: :saved, id: "save-filter"))}
    end
  end

  def handle_event("delete_filter", _params, socket) do
    %{current_user: user, open: open} = socket.assigns
    if open, do: SavedFilters.delete!(user, open.id)
    {:noreply, socket |> put_filters() |> assign(said: gettext("Deleted."))}
  end

  @impl true
  def handle_info(:transactions_changed, socket), do: {:noreply, load(socket)}

  defp load(socket) do
    accounts = Accounts.list(socket.assigns.current_user)
    socket |> assign(accounts: accounts, choices: nil) |> put_choices() |> put_totals()
  end

  def refresh(socket) do
    send_update(SpendingWeb.TransactionsComponent, id: "all-transactions")
    load(socket)
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: :filter, id: "search"))

  defp put_filters(socket),
    do: socket |> assign(:filters, SavedFilters.list(socket.assigns.current_user)) |> put_saved()

  # Which of the saved filters it is, or else a form to save it
  defp put_saved(socket) do
    %{filters: filters, address: address} = socket.assigns

    assign(socket,
      open: Enum.find(filters, &(Spending.SavedFilter.address(&1) == address)),
      saved: to_form(SavedFilters.change(), as: :saved, id: "save-filter")
    )
  end

  # Looked up once they are to be seen
  defp put_choices(%{assigns: %{more: true, choices: nil}} = socket) do
    user = socket.assigns.current_user

    assign(socket, :choices, %{
      categories: Categories.choices(user, Selection.split(socket.assigns.address["category"])),
      merchants: Accounts.merchants(user),
      tags: Accounts.tags(user)
    })
  end

  defp put_choices(socket), do: socket

  defp put_totals(socket) do
    %{current_user: user, selection: selection} = socket.assigns
    assign(socket, :totals, if(selection, do: Totals.list(user, selection), else: []))
  end

  defp title(nil), do: gettext("All Transactions")

  defp title(selection),
    do: if(Selection.search?(selection), do: gettext("Found"), else: Net.title(selection))

  # A total says what it is about. The form says it of a search.
  defp about(accounts, selection) do
    names = for a <- accounts, a.id in (selection[:accounts] || []), do: Account.label(a)
    Enum.join([Net.period(selection) | names], ", ")
  end

  defp account_choices(accounts, chosen) do
    # Most Users have every Account in their totals.
    counted =
      if chosen == "counted" or Enum.any?(accounts, &(not &1.counted)),
        do: [{gettext("Those in my totals"), "counted"}],
        else: []

    budget =
      if match?("budget:" <> _, chosen), do: [{gettext("Those of the Budget"), chosen}], else: []

    [{gettext("All Accounts"), "all"} | counted ++ budget] ++
      for(a <- accounts, do: {Account.label(a), a.id})
  end

  # One that is chosen stays, even if nothing has it now.
  defp currencies(accounts, chosen) do
    for c <- Enum.uniq(Enum.map(accounts, & &1.currency) ++ one(chosen)),
        do: {Money.name(c), c}
  end

  defp one(chosen) when chosen in [nil, ""], do: []
  defp one(chosen), do: [chosen]

  # A report may lead here with several, which stay chosen until another one is.
  defp options(options, "none"), do: [{gettext("No Category"), "none"} | options]

  defp options(options, chosen) do
    case Selection.split(chosen) do
      [_, _ | _] = several ->
        names = for id <- several, do: Enum.find_value(options, id, fn {n, v} -> v == id && n end)
        [{Enum.join(names, ", "), chosen} | options]

      _ ->
        options
    end
  end

  defp named(names, chosen), do: names |> Enum.concat(one(chosen)) |> Enum.uniq() |> with_text()
  defp with_text(names), do: for(name <- names, name =~ "\n" == false, do: {name, name})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:transactions} title={gettext("Transactions")}>
      <.panel :if={@accounts != []} title={gettext("Search")} id="find">
        <nav :if={@filters != []} id="filters" class="filters" aria-label={gettext("Saved filters")}>
          <.button
            :for={filter <- @filters}
            patch={Selection.to_path(Spending.SavedFilter.address(filter))}
            aria-current={@open && @open.id == filter.id && "true"}
          >
            {filter.name}
          </.button>
        </nav>
        <.form for={@form} class="search" phx-change="search" phx-submit="search">
          <.input
            field={@form[:text]}
            type="search"
            label={gettext("Name, note, amount, Category or tag")}
            maxlength="200"
            autocomplete="off"
            phx-debounce="250"
          />
          <.button :if={!@more} phx-click="more">{gettext("More filters")}</.button>
          <.filters :if={@more} form={@form} choices={@choices} accounts={@accounts} />
        </.form>
      </.panel>
      <.panel :if={@selection == nil} title={gettext("Accounts")} id="all-accounts">
        <:aside>
          <div class="actions">
            <.button navigate={~p"/connections"}>{gettext("Connect SimpleFIN")}</.button>
            <.button navigate={~p"/accounts/new"} data-shortcut="a">{gettext("Add an Account")}</.button>
          </div>
        </:aside>
        <p :if={@accounts == []}>
          {gettext("Connect your banks, or add an Account to keep by hand.")}
        </p>
        <.account_cards :if={@accounts != []} accounts={@accounts} />
      </.panel>
      <.panel :if={@accounts != [] || @selection} title={title(@selection)} id="list">
        <:aside>
          <div class="actions">
            <.button :if={@accounts != []} href={~p"/transactions.csv?#{@address}"}>
              {gettext("Export as CSV")}
            </.button>
            <.button :if={@selection} patch={~p"/transactions"}>
              {gettext("Show all Transactions")}
            </.button>
          </div>
        </:aside>
        <Net.sum :if={@selection} selection={@selection} totals={@totals} />
        <p :if={@selection && !Selection.search?(@selection)}>{about(@accounts, @selection)}</p>
        <div :if={@selection} class="keep">
          <.form :if={!@open} for={@saved} phx-submit="save_filter">
            <.input
              field={@saved[:name]}
              label={gettext("Name to save this filter by")}
              maxlength="100"
              autocomplete="off"
            />
            <.button type="submit">{gettext("Save")}</.button>
          </.form>
          <.button :if={@open} phx-click="delete_filter">{gettext("Delete this filter")}</.button>
          <p role="status">{@said}</p>
        </div>
        <.live_component
          module={SpendingWeb.TransactionsComponent}
          id="all-transactions"
          current_user={@current_user}
          selection={@selection}
          none={
            if @selection,
              do: gettext("There are none."),
              else: gettext("There are none yet. Open an Account to add one.")
          }
        />
      </.panel>
    </Layouts.app>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :choices, :map, required: true
  attr :accounts, :list, required: true

  defp filters(assigns) do
    ~H"""
    <.input field={@form[:from]} type="date" label={gettext("From")} />
    <.input field={@form[:to]} type="date" label={gettext("To")} />
    <.input
      field={@form[:account]}
      type="select"
      label={gettext("Account")}
      options={options(account_choices(@accounts, @form[:account].value), @form[:account].value)}
    />
    <.input
      field={@form[:category]}
      type="select"
      label={gettext("Category")}
      options={options([{gettext("Any"), ""} | @choices.categories], @form[:category].value)}
    />
    <.input
      :for={
        {field, label, names} <- [
          {@form[:merchant], gettext("Merchant"), @choices.merchants},
          {@form[:tag], gettext("Tag"), @choices.tags}
        ]
      }
      field={field}
      type="select"
      label={label}
      options={options([{gettext("Any"), ""} | named(names, field.value)], field.value)}
    />
    <.input
      field={@form[:least]}
      label={gettext("Lowest amount")}
      inputmode="decimal"
      autocomplete="off"
      phx-debounce="250"
    />
    <.input
      field={@form[:most]}
      label={gettext("Highest amount")}
      inputmode="decimal"
      autocomplete="off"
      phx-debounce="250"
    />
    <.input
      field={@form[:way]}
      type="select"
      label={gettext("Way")}
      options={[{gettext("In and out"), ""}, {gettext("In"), "in"}, {gettext("Out"), "out"}]}
    />
    <.input
      field={@form[:moved]}
      type="select"
      label={gettext("Transfers")}
      options={[
        {gettext("With all others"), ""},
        {gettext("Only Transfers"), "yes"},
        {gettext("No Transfers"), "no"}
      ]}
    />
    <.input
      field={@form[:everyday]}
      type="select"
      label={gettext("Bills and paychecks")}
      options={[{gettext("With all others"), ""}, {gettext("Only everyday ones"), "yes"}]}
    />
    <.input
      :if={match?([_, _ | _], currencies(@accounts, @form[:currency].value))}
      field={@form[:currency]}
      type="select"
      label={gettext("Currency")}
      options={[{gettext("Any"), ""} | currencies(@accounts, @form[:currency].value)]}
    />
    <.input
      field={@form[:review]}
      type="select"
      label={gettext("To Review")}
      options={[{gettext("Any"), ""}, {gettext("Only those To Review"), "yes"}]}
    />
    """
  end
end
