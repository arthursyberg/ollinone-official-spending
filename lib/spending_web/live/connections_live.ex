defmodule SpendingWeb.ConnectionsLive do
  @moduledoc "A User's SimpleFIN Connections: how to get a setup token, a place to paste it, how its syncs go, and one on demand."
  use SpendingWeb, :live_view
  import SpendingWeb.SyncStatus, only: [moment: 2]
  alias Spending.{Account, Connections, SimpleFIN, TimeZone}
  alias SpendingWeb.SyncStatus

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: gettext("Connect SimpleFIN"), claiming: nil)
     |> put_form(nil)
     |> load()}
  end

  # In a process of its own: a token works once, so what it gave must be saved
  # even if this page is closed meanwhile.
  @impl true
  def handle_event("connect", %{"connection" => %{"token" => token}}, socket) do
    if socket.assigns.claiming do
      {:noreply, socket}
    else
      page = self()
      user = socket.assigns.current_user
      {:ok, pid} = Task.start(fn -> send(page, {:claimed, Connections.connect(user, token)}) end)
      Process.monitor(pid)
      {:noreply, assign(socket, :claiming, pid)}
    end
  end

  def handle_event("sync", %{"id" => id}, socket) do
    Connections.sync_now(socket.assigns.current_user, id)
    {:noreply, load(socket)}
  end

  @impl true
  def handle_info({:claimed, result}, socket) do
    error = with {:ok, _} <- result, do: nil
    {:noreply, socket |> assign(:claiming, nil) |> put_form(error) |> load()}
  end

  def handle_info({:DOWN, _, :process, pid, _}, %{assigns: %{claiming: pid}} = socket),
    do: {:noreply, socket |> assign(:claiming, nil) |> put_form({:error, :unavailable})}

  def handle_info({:DOWN, _, :process, _, _}, socket), do: {:noreply, socket}

  def refresh(socket), do: load(socket)

  defp load(socket),
    do: assign(socket, :connections, Connections.list(socket.assigns.current_user))

  # The token itself is never sent back.
  defp put_form(socket, error) do
    errors = if error, do: [token: {message(error), []}], else: []
    assign(socket, :form, to_form(%{"token" => ""}, as: :connection, errors: errors))
  end

  defp message({:error, :not_a_token}),
    do: gettext("This isn't a SimpleFIN setup token. Copy the whole token and paste it again.")

  defp message({:error, :used}),
    do:
      gettext(
        "You have already connected with this token, and each works only once. Get a new one to connect again."
      )

  defp message({:error, :refused}),
    do:
      gettext(
        "SimpleFIN refused this token: someone else may have used it before you. If you haven't used it yourself, disable it at SimpleFIN to protect your bank data. Then get a new one."
      )

  defp message({:error, :unavailable}),
    do: gettext("SimpleFIN gave no proper answer. Try again in a few minutes.")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:connections} title={gettext("Connect SimpleFIN")}>
      <.connection :for={connection <- @connections} connection={connection} user={@current_user} />
      <.panel
        title={
          if @connections == [],
            do: gettext("Connect your banks"),
            else: gettext("Connect more banks")
        }
        class="form"
      >
        <p>
          {gettext(
            "SimpleFIN reads your banks and passes on balances and Transactions. It can't move money, and it charges a small fee of its own."
          )}
        </p>
        <ol class="steps">
          <li>
            <.link href={SimpleFIN.create_url()} target="_blank" rel="noopener noreferrer">
              {gettext("Open SimpleFIN in a new tab")}
            </.link>
            {gettext("and sign in, or make an account there.")}
          </li>
          <li>{gettext("Add your banks there.")}</li>
          <li>{gettext("Make a new setup token, and copy all of it.")}</li>
          <li>{gettext("Paste it here. It works only once.")}</li>
        </ol>
        <.form for={@form} id="connect" phx-submit="connect">
          <.input
            field={@form[:token]}
            label={gettext("Setup token")}
            autocomplete="off"
            spellcheck="false"
            required
          />
          <div class="actions">
            <.button type="submit" disabled={@claiming != nil}>
              {if @claiming, do: gettext("Connecting"), else: gettext("Connect")}
            </.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end

  attr :connection, Spending.Connection, required: true
  attr :user, Spending.User, required: true

  defp connection(assigns) do
    institutions =
      assigns.connection.accounts
      |> Enum.map(& &1.institution)
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.sort()

    assigns =
      assign(assigns,
        institutions: institutions,
        possible_at: Connections.possible_at(assigns.connection)
      )

    ~H"""
    <.panel
      title={
        gettext("SimpleFIN, connected %{date}",
          date: day(TimeZone.local(@connection.inserted_at, @user))
        )
      }
      class="connection"
      id={"connection-#{@connection.id}"}
    >
      <p :if={@institutions != []}>{Enum.join(@institutions, ", ")}</p>
      <div role="status">
        <p>{status(@connection, @user)}</p>
        <p :if={@possible_at && !@connection.syncing}>
          {gettext("Today's syncs are used up. The next one is possible on %{time}.",
            time: moment(@possible_at, @user)
          )}
        </p>
        <p :if={@connection.accounts != []}>
          {ngettext("%{count} Account", "%{count} Accounts", length(@connection.accounts))}, {ngettext(
            "%{count} Transaction",
            "%{count} Transactions",
            @connection.transaction_count
          )}
        </p>
      </div>
      <progress
        :if={working?(@connection)}
        max="100"
        value={percent(@connection)}
        aria-label={gettext("How much of a year is in")}
      />
      <SyncStatus.reported errors={@connection.errors} accounts={@connection.accounts} />
      <ul :if={@connection.accounts != []} class="rows">
        <li :for={account <- @connection.accounts} :key={account.id} id={"account-#{account.id}"}>
          <.link navigate={~p"/accounts/#{account}"}>
            <span><b>{Account.name(account)}</b></span>
            <span><SyncStatus.updated account={account} user={@user} /></span>
          </.link>
          <SyncStatus.gaps
            :if={!SyncStatus.still_coming?(@connection)}
            account={account}
            user={@user}
          />
        </li>
      </ul>
      <div class="actions">
        <.button phx-click="sync" phx-value-id={@connection.id} disabled={@connection.syncing}>
          {if @connection.syncing, do: gettext("Syncing"), else: gettext("Sync now")}
        </.button>
        <.button :if={@connection.accounts != []} navigate={~p"/transactions"}>
          {gettext("See your Accounts")}
        </.button>
        <.button class="delete" navigate={~p"/connections/#{@connection}/disconnect"}>
          {gettext("Disconnect")}
        </.button>
      </div>
    </.panel>
    """
  end

  defp working?(connection),
    do: connection.first_synced_at == nil and connection.problem in [nil, :unavailable]

  defp percent(%{history_from: nil}), do: 0

  defp percent(connection) do
    days = DateTime.diff(connection.inserted_at, connection.history_from, :day)
    days |> Kernel.*(100) |> div(365) |> max(0) |> min(100)
  end

  defp status(connection, user) do
    cond do
      problem = SyncStatus.problem(connection) -> problem
      connection.first_synced_at -> done(connection, user)
      connection.history_from == nil -> gettext("Bringing in your Accounts.")
      true -> so_far(connection, user)
    end
  end

  defp done(%{syncing: true}, _), do: gettext("Looking for something new.")

  defp done(connection, user) do
    gettext("All your history is in. The next sync by itself is on %{time}.",
      time: moment(connection.next_sync_at, user)
    )
  end

  defp so_far(connection, user) do
    gettext("Bringing in your history, back to %{date} so far.",
      date: day(TimeZone.local(connection.history_from, user))
    )
  end
end
