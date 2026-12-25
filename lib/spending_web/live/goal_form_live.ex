defmodule SpendingWeb.GoalFormLive do
  @moduledoc "Adds a Goal, or changes or deletes one."
  use SpendingWeb, :live_view
  alias Spending.{Account, Goals, Money}

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    {goal, accounts} =
      if socket.assigns.live_action == :edit do
        goal = Goals.get!(user, params["id"])

        {%{goal | amount_text: Money.plain(goal.amount, goal.currency)},
         Goals.accounts(user, goal)}
      else
        accounts = Goals.accounts(user, Goals.new([]))
        {Goals.new(accounts), accounts}
      end

    title = if goal.id, do: gettext("Change a Goal"), else: gettext("Add a Goal")

    {:ok,
     socket
     |> assign(goal: goal, accounts: accounts, page_title: title)
     |> put_form(Goals.change(user, goal, accounts))}
  end

  @impl true
  def handle_event("change", %{"goal" => params}, socket) do
    %{current_user: user, goal: goal, accounts: accounts} = socket.assigns
    {:noreply, put_form(socket, Goals.change(user, goal, accounts, params))}
  end

  def handle_event("save", %{"goal" => params}, socket) do
    case Goals.save(socket.assigns.current_user, socket.assigns.goal, params) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/goals")}
      {:error, changeset} -> {:noreply, put_form(socket, changeset)}
    end
  end

  def handle_event("delete", _params, socket) do
    Goals.delete!(socket.assigns.current_user, socket.assigns.goal.id)
    {:noreply, push_navigate(socket, to: ~p"/goals")}
  end

  defp put_form(socket, changeset) do
    currency = Ecto.Changeset.get_field(changeset, :currency)

    assign(socket,
      form: to_form(changeset, id: "goal"),
      chosen: Ecto.Changeset.get_field(changeset, :account_ids),
      offered: Enum.filter(socket.assigns.accounts, &(&1.currency == currency))
    )
  end

  defp currencies(accounts),
    do: for(c <- accounts |> Enum.map(& &1.currency) |> Enum.uniq(), do: {Money.name(c), c})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:goals} title={@page_title}>
      <.panel :if={@accounts == [] && !@goal.id} title={@page_title} class="form">
        <p>{gettext("Add an Account first, for the money you save.")}</p>
        <.button navigate={~p"/accounts/new"}>{gettext("Add an Account")}</.button>
      </.panel>
      <.panel :if={@accounts != [] || @goal.id} title={@page_title} class="form">
        <.form for={@form} phx-change="change" phx-submit="save">
          <.input
            field={@form[:name]}
            label={gettext("What you save for")}
            maxlength="100"
            autocomplete="off"
          />
          <.input
            :if={!@goal.id && match?([_, _ | _], currencies(@accounts))}
            field={@form[:currency]}
            type="select"
            label={gettext("Currency")}
            options={currencies(@accounts)}
          />
          <.input
            field={@form[:amount_text]}
            label={gettext("How much you want to have")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input
            field={@form[:date]}
            type="date"
            label={gettext("By when, if there is a date")}
          />
          <fieldset
            class="field"
            aria-describedby={@form[:account_ids].errors != [] && "goal_account_ids-errors"}
          >
            <legend>{gettext("Accounts that count toward it")}</legend>
            <input type="hidden" name="goal[account_ids][]" value="" />
            <div class="choices many">
              <label :for={account <- @offered}>
                <input
                  type="checkbox"
                  id={"account-#{account.id}"}
                  name="goal[account_ids][]"
                  value={account.id}
                  checked={account.id in @chosen}
                />
                <span>{Account.name(account)}</span>
                <.balance account={account} />
              </label>
            </div>
            <.errors field={@form[:account_ids]} />
          </fieldset>
          <div class="actions">
            <.button type="submit">{if @goal.id, do: gettext("Save"), else: gettext("Add")}</.button>
            <.button navigate={~p"/goals"}>{gettext("Cancel")}</.button>
            <.button
              :if={@goal.id}
              class="delete"
              phx-click="delete"
              data-confirm={gettext("Delete this Goal? The money stays where it is.")}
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
