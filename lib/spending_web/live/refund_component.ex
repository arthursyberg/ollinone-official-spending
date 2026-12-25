defmodule SpendingWeb.RefundComponent do
  @moduledoc """
  On the page of one `transaction`: for a Credit, the purchase that it pays back,
  to correct or to find; for a purchase, its refunds and what it cost with those.
  The page is sent `{:answered, id}` after a change.
  """
  use SpendingWeb, :live_component
  alias Spending.{Account, Money, Refunds, Transaction}

  @step 10

  @impl true
  def mount(socket), do: {:ok, assign(socket, search: "", limit: @step)}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    %{current_user: user, transaction: transaction} = socket.assigns

    if Decimal.positive?(transaction.amount) do
      {:ok,
       socket |> assign(purchase: Refunds.purchase(user, transaction), refunds: []) |> find()}
    else
      {:ok, assign(socket, :refunds, Refunds.refunds(user, transaction))}
    end
  end

  @impl true
  def handle_event("search", %{"refund" => %{"search" => search}}, socket),
    do: {:noreply, socket |> assign(search: search, limit: @step) |> find()}

  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:limit, &(&1 + @step)) |> find()}

  def handle_event("choose", params, socket),
    do: said(socket, &Refunds.choose(&1, &2, params["purchase"]))

  def handle_event("leave", _params, socket), do: said(socket, &Refunds.leave/2)

  defp said(socket, say) do
    %{current_user: user, transaction: %{id: id}} = socket.assigns

    # Whatever was changed in another window meanwhile, the page then shows.
    case say.(user, id) do
      {:ok, _} -> :ok
      {:error, :no_refund} -> :ok
    end

    send(self(), {:answered, id})
    {:noreply, socket}
  end

  # Without a search, only what is likely, and only if there is none yet.
  defp find(socket) do
    %{current_user: user, transaction: transaction, purchase: purchase} = socket.assigns
    %{search: search, limit: limit} = socket.assigns

    {found, more} =
      if String.trim(search) == "" and (purchase != nil or chosen?(transaction)),
        do: {[], false},
        else: Refunds.purchases(user, transaction, search, limit)

    found = if purchase, do: Enum.reject(found, &(&1.id == purchase.id)), else: found
    assign(socket, found: found, more: more)
  end

  defp chosen?(%{edit: edit}), do: edit != nil and edit.refund_chosen

  defp cost(transaction, refunds),
    do: Enum.reduce(refunds, transaction.amount, &Decimal.add(&1.amount, &2)) |> Decimal.negate()

  @impl true
  def render(%{transaction: %{amount: amount}} = assigns) do
    assigns = assign(assigns, :credit, Decimal.positive?(amount))

    ~H"""
    <div id={@id} class="refund">
      <.panel :if={@credit} title={gettext("Refund")} class="form">
        <%= cond do %>
          <% @purchase -> %>
            <p>
              {gettext("This pays back a purchase, and has its Category unless you choose another:")}
            </p>
            <p id="purchase"><.purchase transaction={@purchase} /></p>
          <% chosen?(@transaction) -> %>
            <p>{gettext("You said that this pays back no purchase.")}</p>
          <% true -> %>
            <p>{gettext("If this pays back a purchase, say which one.")}</p>
        <% end %>
        <div :if={@purchase || chosen?(@transaction)} class="actions">
          <.button :if={@purchase} phx-click="choose" phx-target={@myself}>
            {gettext("It doesn't pay this back")}
          </.button>
          <.button :if={chosen?(@transaction)} phx-click="leave" phx-target={@myself}>
            {gettext("Let Spending choose")}
          </.button>
        </div>
        <.form
          :let={f}
          for={to_form(%{"search" => @search}, as: :refund, id: "refund")}
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
        >
          <.input
            field={f[:search]}
            label={gettext("Find the purchase, by name or amount")}
            autocomplete="off"
            phx-debounce="200"
          />
        </.form>
        <p :if={String.trim(@search) != "" && @found == []} role="status">
          {gettext("There is no such purchase.")}
        </p>
        <ul :if={@found != []} class="rows" id="purchases">
          <li :for={purchase <- @found}>
            <span id={"purchase-#{purchase.id}"}><.purchase transaction={purchase} /></span>
            <.button
              phx-click="choose"
              phx-value-purchase={purchase.id}
              phx-target={@myself}
              aria-describedby={"purchase-#{purchase.id}"}
            >
              {gettext("It pays this back")}
            </.button>
          </li>
        </ul>
        <.button :if={@more} phx-click="more" phx-target={@myself}>{gettext("Show more")}</.button>
      </.panel>
      <.panel :if={@refunds != []} title={gettext("Refunds")} class="form">
        <ul class="rows" id="refunds">
          <li :for={refund <- @refunds}><span><.purchase transaction={refund} /></span></li>
        </ul>
        <p id="cost">
          {gettext("What it really cost: %{amount}",
            amount: Money.format(cost(@transaction, @refunds), @transaction.account.currency)
          )}
        </p>
      </.panel>
    </div>
    """
  end

  attr :transaction, Transaction, required: true

  defp purchase(assigns) do
    ~H"""
    <.link navigate={~p"/transactions/#{@transaction}"}>{Transaction.name(@transaction)}</.link>, {day(
      @transaction.date
    )}, {Account.name(@transaction.account)}
    <.amount value={@transaction.amount} currency={@transaction.account.currency} signed />
    """
  end
end
