defmodule SpendingWeb.DuplicatesComponent do
  @moduledoc """
  Asks a User about possible duplicates: all of theirs, or only those about the
  `transaction` with that id. Draws nothing if there are none. The page is sent
  `{:answered, id}` after an answer, with the id of the Transaction that stays.
  It loads again whenever the page draws it anew.
  """
  use SpendingWeb, :live_component
  alias Spending.{Account, Duplicates, Transaction}

  @impl true
  def mount(socket), do: {:ok, assign(socket, transaction: nil)}

  @impl true
  def update(assigns, socket), do: {:ok, socket |> assign(assigns) |> load()}

  @impl true
  def handle_event("same", %{"gone" => gone, "came" => came}, socket),
    do: answered(socket, Duplicates.same(socket.assigns.current_user, gone, came))

  def handle_event("separate", %{"gone" => gone}, socket),
    do: answered(socket, Duplicates.separate(socket.assigns.current_user, gone))

  # If a sync or another window was first, there is only less to ask.
  defp answered(socket, result) do
    with {:ok, id} <- result, do: send(self(), {:answered, id})
    {:noreply, load(socket)}
  end

  defp load(socket) do
    %{current_user: user, transaction: id} = socket.assigns
    assign(socket, :questions, Duplicates.questions(user, id))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="duplicates">
      <.panel :if={@questions != []} title={gettext("Possible duplicates")}>
        <p>
          {gettext(
            "Your bank no longer lists a purchase, and Spending isn't sure whether it became another one. All of them count until you say."
          )}
        </p>
        <section
          :for={{gone, came} <- @questions}
          :key={gone.id}
          id={"asked-#{gone.id}"}
          class="duplicate"
        >
          <h3 id={"gone-#{gone.id}"}>{gettext("What became of this one?")}</h3>
          <p><.purchase transaction={gone} /></p>
          <ul class="rows">
            <li :for={other <- came} :key={other.id} id={"asked-#{gone.id}-#{other.id}"}>
              <span id={"came-#{gone.id}-#{other.id}"}><.purchase transaction={other} /></span>
              <.button
                phx-click="same"
                phx-value-gone={gone.id}
                phx-value-came={other.id}
                phx-target={@myself}
                aria-describedby={"gone-#{gone.id} came-#{gone.id}-#{other.id}"}
              >
                {gettext("It became this one")}
              </.button>
            </li>
          </ul>
          <.button
            phx-click="separate"
            phx-value-gone={gone.id}
            phx-target={@myself}
            aria-describedby={"gone-#{gone.id}"}
          >
            {gettext("They are all separate purchases")}
          </.button>
        </section>
      </.panel>
    </div>
    """
  end

  attr :transaction, Transaction, required: true

  defp purchase(assigns) do
    ~H"""
    <.link navigate={~p"/transactions/#{@transaction}"}>{Transaction.name(@transaction)}</.link>, {day(
      @transaction.date
    )}, {Account.name(@transaction.account)}{if @transaction.pending,
      do: ", " <> gettext("Pending")}
    <.amount value={@transaction.amount} currency={@transaction.account.currency} signed />
    """
  end
end
