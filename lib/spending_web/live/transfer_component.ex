defmodule SpendingWeb.TransferComponent do
  @moduledoc """
  On the page of one `transaction`: the other side, if it moved money between the
  User's own Accounts, to correct or to find. It draws nothing for a refund, nor
  for a User with one Account. The page is sent `{:answered, id}` after a change.
  """
  use SpendingWeb, :live_component
  alias Spending.{Accounts, Transfers}

  @step 10

  @impl true
  def mount(socket), do: {:ok, assign(socket, search: "", limit: @step)}

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, assigns)
    %{current_user: user, transaction: transaction} = socket.assigns
    chosen = Transfers.chosen?(transaction)
    other = Transfers.other(user, transaction)

    shown =
      transaction.refund == nil and
        (chosen or other != nil or match?([_, _ | _], Accounts.list_own(user)))

    {:ok, socket |> assign(other: other, chosen: chosen, shown: shown) |> find()}
  end

  @impl true
  def handle_event("search", %{"transfer" => %{"search" => search}}, socket),
    do: {:noreply, socket |> assign(search: search, limit: @step) |> find()}

  def handle_event("more", _params, socket),
    do: {:noreply, socket |> update(:limit, &(&1 + @step)) |> find()}

  def handle_event("link", %{"other" => other}, socket),
    do: said(socket, &Transfers.link(&1, &2, other))

  def handle_event("refuse", _params, socket), do: said(socket, &Transfers.refuse/2)
  def handle_event("leave", _params, socket), do: said(socket, &Transfers.leave/2)

  defp said(socket, say) do
    %{current_user: user, transaction: %{id: id}} = socket.assigns

    # Whatever was changed in another window meanwhile, the page then shows.
    case say.(user, id) do
      {:ok, _} -> :ok
      {:error, :no_transfer} -> :ok
    end

    send(self(), {:answered, id})
    {:noreply, socket}
  end

  # Without a search, only what is likely, and only if there is none yet.
  defp find(socket) do
    %{current_user: user, transaction: transaction, other: other} = socket.assigns
    %{search: search, limit: limit, chosen: chosen, shown: shown} = socket.assigns

    {found, more} =
      if not shown or (String.trim(search) == "" and (other != nil or chosen)),
        do: {[], false},
        else: Transfers.others(user, transaction, search, limit)

    found = if other, do: Enum.reject(found, &(&1.id == other.id)), else: found
    assign(socket, found: found, more: more)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="refund">
      <.panel :if={@shown} title={gettext("Transfer")} class="form">
        <%= cond do %>
          <% @other -> %>
            <p>{gettext("This money moved between your own Accounts. The other side is:")}</p>
            <p id="other-side"><.transaction_line transaction={@other} /></p>
          <% @chosen -> %>
            <p>{gettext("You said that this is no Transfer.")}</p>
          <% true -> %>
            <p>
              {gettext("If this money moved between your own Accounts, say what the other side is.")}
            </p>
        <% end %>
        <div :if={@other || @chosen} class="actions">
          <.button :if={@other} phx-click="refuse" phx-target={@myself}>
            {gettext("It isn't a Transfer")}
          </.button>
          <.button :if={@chosen} phx-click="leave" phx-target={@myself}>
            {gettext("Let Spending choose")}
          </.button>
        </div>
        <.form
          :let={f}
          for={to_form(%{"search" => @search}, as: :transfer, id: "transfer")}
          phx-change="search"
          phx-submit="search"
          phx-target={@myself}
        >
          <.input
            field={f[:search]}
            label={gettext("Find the other side, by name or amount")}
            autocomplete="off"
            phx-debounce="200"
          />
        </.form>
        <p :if={String.trim(@search) != "" && @found == []} role="status">
          {gettext("There is no such Transaction in your other Accounts.")}
        </p>
        <ul :if={@found != []} class="rows" id="other-sides">
          <li :for={other <- @found} :key={other.id} id={"found-side-#{other.id}"}>
            <span id={"other-#{other.id}"}><.transaction_line transaction={other} /></span>
            <.button
              phx-click="link"
              phx-value-other={other.id}
              phx-target={@myself}
              aria-describedby={"other-#{other.id}"}
            >
              {gettext("This is it")}
            </.button>
          </li>
        </ul>
        <.button :if={@more} phx-click="more" phx-target={@myself}>{gettext("Show more")}</.button>
      </.panel>
    </div>
    """
  end
end
