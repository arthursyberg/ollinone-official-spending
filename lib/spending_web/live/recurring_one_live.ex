defmodule SpendingWeb.RecurringOneLive do
  @moduledoc """
  One Recurring Transaction, at the id of any Transaction of it: what it was found from,
  and for its User, correcting or dismissing it.
  """
  use SpendingWeb, :live_view
  alias Spending.{Account, Cadence, RecurringPlan}
  alias SpendingWeb.Recurring

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    plan = Spending.Recurring.get!(socket.assigns.current_user, id, :see)
    {:ok, socket |> assign(said: nil, id: id) |> show(plan)}
  end

  # For its User it is a form to fill in.
  def refresh(%{assigns: %{own: true}} = socket), do: socket

  def refresh(socket) do
    %{current_user: user, id: id} = socket.assigns
    show(socket, Spending.Recurring.get!(user, id, :see))
  end

  @impl true
  def handle_event("change", %{"recurring" => params}, socket) do
    %{current_user: user, plan: plan} = socket.assigns
    {:noreply, put_form(socket, Spending.Recurring.change(user, plan, params))}
  end

  def handle_event("save", %{"recurring" => params}, socket) do
    case Spending.Recurring.correct(socket.assigns.current_user, socket.assigns.plan, params) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/bills")}
      {:error, changeset} -> {:noreply, put_form(socket, changeset)}
    end
  end

  def handle_event("dismiss", _params, socket) do
    :ok = Spending.Recurring.dismiss(socket.assigns.current_user, socket.assigns.plan)
    {:noreply, push_navigate(socket, to: ~p"/bills")}
  end

  def handle_event("bring_back", _params, socket) do
    :ok = Spending.Recurring.dismiss(socket.assigns.current_user, socket.assigns.plan, false)
    {:noreply, push_navigate(socket, to: ~p"/bills")}
  end

  def handle_event("forget", _params, socket) do
    :ok = Spending.Recurring.forget(socket.assigns.current_user, socket.assigns.plan)
    {:noreply, push_navigate(socket, to: ~p"/bills")}
  end

  defp show(socket, plan) do
    user = socket.assigns.current_user

    socket
    |> assign(
      plan: plan,
      page_title: plan.name,
      transactions: Spending.Recurring.transactions(user, plan),
      own: plan.account.shared_by == nil
    )
    |> put_form(Spending.Recurring.change(user, plan))
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: "recurring"))

  defp cadences, do: for(cadence <- Cadence.all(), do: {Recurring.cadence(cadence), cadence})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:recurring} title={@page_title}>
      <.panel title={@plan.name} id="one">
        <p class="balance">
          <.amount value={@plan.amount} currency={@plan.account.currency} signed />
        </p>
        <p class="sides">
          <span>{Recurring.cadence(@plan.cadence)}</span>
          <span>
            <.amount value={Decimal.abs(@plan.yearly)} currency={@plan.account.currency} />
            {gettext("a year")}
          </span>
          <span :if={!@plan.dismissed}>{gettext("next on %{day}", day: day(@plan.next))}</span>
          <span>{Account.label(@plan.account)}</span>
        </p>
        <div :if={!@plan.dismissed} class="notes"><Recurring.notes plan={@plan} /></div>
        <div :if={@plan.dismissed && @own}>
          <p>{gettext("You said that this isn't recurring.")}</p>
          <.button phx-click="bring_back">{gettext("Bring it back")}</.button>
        </div>
      </.panel>
      <.panel :if={@own && !@plan.dismissed} title={gettext("Correct it")} class="form">
        <.form for={@form} id="recurring" phx-change="change" phx-submit="save">
          <.input
            field={@form[:name]}
            label={gettext("Name")}
            maxlength="200"
            autocomplete="off"
          />
          <.input
            field={@form[:cadence]}
            type="select"
            label={gettext("How often it comes")}
            options={cadences()}
          />
          <.input
            field={@form[:amount_text]}
            label={
              if RecurringPlan.paycheck?(@plan),
                do: gettext("How much you expect to get"),
                else: gettext("How much you expect to pay")
            }
            inputmode="decimal"
            autocomplete="off"
          />
          <.input field={@form[:date]} type="date" label={gettext("When it comes next")} />
          <div class="actions">
            <.button type="submit">{gettext("Save")}</.button>
            <.button navigate={~p"/bills"}>{gettext("Cancel")}</.button>
            <.button :if={@plan.corrected} phx-click="forget">
              {gettext("Undo my corrections")}
            </.button>
            <.button class="delete" phx-click="dismiss">{gettext("Not recurring")}</.button>
          </div>
        </.form>
      </.panel>
      <.panel title={gettext("Found from these Transactions")}>
        <.transaction_list transactions={@transactions} show_account={false} />
      </.panel>
    </Layouts.app>
    """
  end
end
