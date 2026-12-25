defmodule SpendingWeb.BudgetFormLive do
  @moduledoc "Adds a Budget, or changes or deletes one."
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Budgets, Categories, Category, Money}

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user
    accounts = Accounts.list(user)

    budget =
      if socket.assigns.live_action == :edit,
        do: Budgets.get!(user, params["id"]),
        else: Budgets.new(accounts)

    title = if budget.id, do: gettext("Change a Budget"), else: gettext("Add a Budget")

    {:ok,
     socket
     |> assign(budget: budget, accounts: accounts, page_title: title, suggested: nil)
     |> assign(categories: offered(user, budget))
     |> put_form(Budgets.change(budget, accounts))}
  end

  # Those the User hasn't hidden, and those that have an amount
  defp offered(user, budget) do
    for top <- Categories.list(user),
        subs = Enum.filter(top.subcategories, &(shown?(&1) or has?(budget, &1))),
        shown?(top) or has?(budget, top) or subs != [],
        do: {top, subs}
  end

  defp shown?(category), do: not category.hidden
  defp has?(budget, category), do: is_map_key(budget.amounts, category.id)

  @impl true
  def handle_event("change", %{"budget" => params}, socket) do
    %{budget: budget, accounts: accounts} = socket.assigns
    {:noreply, put_form(socket, Budgets.change(budget, accounts, params))}
  end

  # Where nothing is written yet, neither there, nor in what it is in or has in it
  def handle_event("suggest", _params, socket) do
    %{form: form, suggestions: suggestions, chosen: chosen, amounts: amounts} = socket.assigns
    currency = form[:currency].value

    more =
      for {top, subs} <- socket.assigns.categories,
          amount = suggestions[top.id],
          not Enum.any?([top | subs], &is_map_key(amounts, &1.id)),
          into: %{},
          do: {top.id, Money.plain(amount, currency)}

    params =
      Map.merge(form.params, %{
        "account_ids" => chosen,
        "amounts" => Map.merge(amounts, more)
      })

    %{budget: budget, accounts: accounts} = socket.assigns
    {:noreply, put_form(socket, Budgets.change(budget, accounts, params))}
  end

  def handle_event("save", %{"budget" => params}, socket) do
    case Budgets.save(socket.assigns.current_user, socket.assigns.budget, params) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/budgets")}
      {:error, changeset} -> {:noreply, put_form(socket, changeset)}
    end
  end

  def handle_event("delete", _params, socket) do
    Budgets.delete!(socket.assigns.current_user, socket.assigns.budget.id)
    {:noreply, push_navigate(socket, to: ~p"/budgets")}
  end

  defp put_form(socket, changeset) do
    get = &Ecto.Changeset.get_field(changeset, &1)
    {currency, chosen} = {get.(:currency), get.(:account_ids)}

    socket =
      if socket.assigns.suggested == {currency, chosen} do
        socket
      else
        assign(socket,
          suggested: {currency, chosen},
          suggestions: Budgets.suggest(socket.assigns.current_user, chosen, currency)
        )
      end

    # Only once it is sent, as nothing is wrong with what isn't filled in yet
    errors = if changeset.action, do: Keyword.get_values(changeset.errors, :amounts), else: []

    assign(socket,
      form: to_form(changeset, id: "budget"),
      chosen: chosen,
      amounts: get.(:amounts),
      wrong: for({text, [category: id]} <- errors, into: %{}, do: {id, text}),
      missing: Enum.find_value(errors, fn {text, opts} -> opts == [] && text end),
      offered: Enum.filter(socket.assigns.accounts, &(&1.currency == currency))
    )
  end

  defp currencies(accounts),
    do: for(c <- accounts |> Enum.map(& &1.currency) |> Enum.uniq(), do: {Money.name(c), c})

  attr :category, Category, required: true
  attr :value, :string, required: true
  attr :currency, :string, required: true
  attr :suggestion, :any, required: true
  attr :error, :string, required: true

  defp limit(assigns) do
    id = "amount-#{assigns.category.id}"

    described =
      Enum.join(
        for(
          {true, name} <- [{assigns.suggestion != nil, "before"}, {assigns.error != nil, "error"}],
          do: "#{id}-#{name}"
        ),
        " "
      )

    assigns = assign(assigns, id: id, described: if(described != "", do: described))

    ~H"""
    <div class="row">
      <.category category={@category} />
      <small :if={@suggestion} id={@id <> "-before"}>
        {gettext("about %{amount} a month",
          amount: Money.format(@suggestion, @currency)
        )}
      </small>
      <input
        type="text"
        id={@id}
        name={"budget[amounts][#{@category.id}]"}
        value={@value}
        inputmode="decimal"
        autocomplete="off"
        aria-label={Category.full_name(@category)}
        aria-invalid={@error && "true"}
        aria-describedby={@described}
      />
    </div>
    <p :if={@error} id={@id <> "-error"} class="error">{@error}</p>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:budgets} title={@page_title}>
      <.panel :if={@accounts == [] && !@budget.id} title={@page_title} class="form">
        <p>{gettext("Add an Account first, for the money you spend.")}</p>
        <.button navigate={~p"/accounts/new"}>{gettext("Add an Account")}</.button>
      </.panel>
      <.panel :if={@accounts != [] || @budget.id} title={@page_title}>
        <.form for={@form} phx-change="change" phx-submit="save" class="budget-form">
          <div class="form">
            <.input
              field={@form[:name]}
              label={gettext("What to call it")}
              maxlength="100"
              autocomplete="off"
            />
            <.input
              :if={!@budget.id && match?([_, _ | _], currencies(@accounts))}
              field={@form[:currency]}
              type="select"
              label={gettext("Currency")}
              options={currencies(@accounts)}
            />
            <.input
              field={@form[:kind]}
              type="radio"
              label={gettext("How you want to plan")}
              options={[
                {gettext("Limits for some Categories"), "limits"},
                {gettext("Assign all my money"), "all"}
              ]}
            />
            <p :if={to_string(@form[:kind].value) == "all"}>
              {gettext(
                "You give all that comes in to Categories, and see what is still to assign. What you spend on anything without an amount comes out of that."
              )}
            </p>
            <fieldset
              class="field"
              aria-describedby={@form[:account_ids].errors != [] && "budget_account_ids-errors"}
            >
              <legend>{gettext("Accounts it covers")}</legend>
              <input type="hidden" name="budget[account_ids][]" value="" />
              <div class="choices many">
                <label :for={account <- @offered}>
                  <input
                    type="checkbox"
                    id={"account-#{account.id}"}
                    name="budget[account_ids][]"
                    value={account.id}
                    checked={account.id in @chosen}
                  />
                  <span>{Account.label(account)}</span>
                </label>
              </div>
              <.errors field={@form[:account_ids]} />
            </fieldset>
            <div class="choices many field">
              <input type="hidden" name="budget[rolls]" value="false" />
              <label>
                <input
                  type="checkbox"
                  id="budget_rolls"
                  name="budget[rolls]"
                  value="true"
                  checked={to_string(@form[:rolls].value) == "true"}
                />
                <span>
                  {gettext("What is left, or was too much, goes on to the next month")}
                </span>
              </label>
            </div>
          </div>
          <fieldset class="field" aria-describedby={@missing && "amounts-missing"}>
            <legend>{gettext("What may go to each Category in a month")}</legend>
            <p>
              {gettext(
                "An amount counts for all that is in the Category. Leave out those you don't want to plan."
              )}
            </p>
            <p :if={@suggestions != %{}} class="actions">
              <.button phx-click="suggest">{gettext("Fill in what I spent before")}</.button>
              <span>
                {gettext("That is the average of up to three past months, without what you hid.")}
              </span>
            </p>
            <p :if={@missing} id="amounts-missing" class="error">{@missing}</p>
            <ul class="categories">
              <li :for={{top, subs} <- @categories}>
                <.limit
                  category={top}
                  currency={@form[:currency].value}
                  value={@amounts[top.id]}
                  suggestion={@suggestions[top.id]}
                  error={@wrong[top.id]}
                />
                <ul :if={subs != []}>
                  <li :for={sub <- subs}>
                    <.limit
                      category={sub}
                      currency={@form[:currency].value}
                      value={@amounts[sub.id]}
                      suggestion={@suggestions[sub.id]}
                      error={@wrong[sub.id]}
                    />
                  </li>
                </ul>
              </li>
            </ul>
          </fieldset>
          <div class="actions">
            <.button type="submit">
              {if @budget.id, do: gettext("Save"), else: gettext("Add")}
            </.button>
            <.button navigate={~p"/budgets"}>{gettext("Cancel")}</.button>
            <.button
              :if={@budget.id}
              class="delete"
              phx-click="delete"
              data-confirm={gettext("Delete this Budget? Your Transactions stay as they are.")}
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
