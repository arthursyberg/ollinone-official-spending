defmodule SpendingWeb.NetWorthLive do
  @moduledoc "What the User owns minus what they owe, over time, and what that is made of."
  use SpendingWeb, :live_view
  alias Spending.{Accounts, Money, NetWorth, Possessions}
  alias SpendingWeb.{Chart, Selection}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(:page_title, gettext("Net Worth")) |> refresh()}

  def refresh(socket) do
    user = socket.assigns.current_user

    assign(socket,
      worths: NetWorth.list(user),
      accounts: Accounts.list(user),
      possessions: Possessions.list(user)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:net_worth} title={gettext("Net Worth")}>
      <.panel :if={@worths == []} title={gettext("Net Worth")}>
        <p>{gettext("There is no money to show yet.")}</p>
      </.panel>
      <.panel
        :for={worth <- @worths}
        title={title(worth, @worths)}
        class="net-worth"
        data-currency={worth.currency}
      >
        <p class="balance">
          <.amount value={worth.now} currency={worth.currency} />
        </p>
        <p class="sides">
          <span>
            <.amount value={worth.owned} currency={worth.currency} /> {gettext("you own")}
          </span>
          <span>
            <.amount value={worth.owed} currency={worth.currency} /> {gettext("you owe")}
          </span>
        </p>
        <p :if={match?([_], worth.points)}>
          {gettext("Its history starts today. From tomorrow on, you see here how it changes.")}
        </p>
        <Chart.line
          :if={match?([_, _ | _], worth.points)}
          id={"chart-#{Base.url_encode64(worth.currency, padding: false)}"}
          title={title(worth, @worths)}
          points={worth.points}
          currency={worth.currency}
          path={&behind(worth.currency, &1, &2)}
        />
      </.panel>
      <.panel title={gettext("Your Possessions")}>
        <:aside>
          <.button navigate={~p"/possessions/new"} data-shortcut="a">{gettext("Add a Possession")}</.button>
        </:aside>
        <p :if={@possessions == []}>
          {gettext("Add your home, a car or anything else that is worth something.")}
        </p>
        <ul :if={@possessions != []} id="possessions" class="rows">
          <li
            :for={possession <- @possessions}
            :key={possession.id}
            id={"possession-#{possession.id}"}
          >
            <.link navigate={~p"/possessions/#{possession}"}>
              <span>
                <b>{possession.name}</b>
                <small>{gettext("Since %{day}", day: day(possession.date))}</small>
              </span>
              <.amount value={possession.amount} currency={possession.currency} />
            </.link>
          </li>
        </ul>
      </.panel>
      <.panel :if={Enum.any?(@accounts, & &1.counted)} title={gettext("Your Accounts")}>
        <:aside><.button navigate={~p"/forecast"}>{gettext("See the forecast")}</.button></:aside>
        <.account_cards accounts={@accounts} counted />
      </.panel>
    </Layouts.app>
    """
  end

  defp title(_, [_]), do: gettext("Net Worth")

  defp title(worth, _),
    do: gettext("Net Worth in %{currency}", currency: Money.name(worth.currency))

  # The Transactions since the point before
  defp behind(currency, before, date) do
    from = if before, do: Date.add(before, 1), else: date
    Selection.path(%{period: Date.range(from, date), currency: currency})
  end
end
