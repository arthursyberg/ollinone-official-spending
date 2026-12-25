defmodule SpendingWeb.RecurringLive do
  @moduledoc "Bills, subscriptions and paychecks: the next ones, a month of them, and what each comes to in a year."
  use SpendingWeb, :live_view
  alias Spending.{Month, RecurringPlan}
  alias SpendingWeb.{Net, Recurring, Selection}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(:page_title, gettext("Bills")) |> refresh()}

  def refresh(socket) do
    user = socket.assigns.current_user
    today = SpendingWeb.Today.date(socket)
    {dismissed, plans} = Enum.split_with(Spending.Recurring.all(user), & &1.dismissed)

    {paychecks, bills} = Enum.split_with(plans, &RecurringPlan.paycheck?/1)

    assign(socket,
      today: today,
      plans: plans,
      expected: user |> Spending.Recurring.still_expected(plans) |> Enum.sort(),
      month_end: Month.of(user, today).last,
      bills: dearest_first(bills),
      paychecks: dearest_first(paychecks),
      # Those of somebody else are for them to bring back.
      dismissed: dismissed |> Enum.reject(& &1.account.shared_by) |> dearest_first()
    )
  end

  @impl true
  def handle_params(params, _uri, socket) do
    user = socket.assigns.current_user

    date =
      case Selection.date(params["month"]) do
        {:ok, date} -> date
        :error -> socket.assigns.today
      end

    month = Month.of(user, date)

    {:noreply,
     assign(socket,
       month: month,
       before: Month.before(user, month).first,
       next: Month.next(user, month).first
     )}
  end

  defp dearest_first(plans) do
    plans
    |> Enum.sort_by(&Decimal.abs(&1.yearly), {:desc, Decimal})
    |> Enum.sort_by(& &1.account.currency)
  end

  # By currency, in the Accounts that the User counts as their own
  defp yearly(plans) do
    plans
    |> Enum.filter(& &1.account.counted)
    |> Enum.group_by(& &1.account.currency, &Decimal.abs(&1.yearly))
    |> Enum.map(fn {currency, sums} -> {currency, Enum.reduce(sums, &Decimal.add/2)} end)
    |> Enum.sort()
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:recurring} title={@page_title}>
      <.panel :if={@plans == []} title={gettext("Bills")}>
        <p>
          {gettext(
            "Nothing that repeats was found yet. A bill, subscription or paycheck shows up here by itself once it came a few times."
          )}
        </p>
      </.panel>
      <.panel :if={@plans != []} title={gettext("Coming up")}>
        <:aside>
          <p :if={@expected != []} class="sides" id="expected">
            <span>{gettext("Still expected up to %{day}:", day: day(@month_end))}</span>
            <span :for={{currency, sums} <- @expected} class="sides">
              <span :if={Decimal.positive?(sums.bills)}>
                <.amount value={sums.bills} currency={currency} /> {gettext("in bills")}
              </span>
              <span :if={Decimal.positive?(sums.paychecks)}>
                <.amount value={sums.paychecks} currency={currency} /> {gettext("coming in")}
              </span>
            </span>
          </p>
        </:aside>
        <Recurring.coming_up plans={@plans} today={@today} />
        <.button navigate={~p"/forecast"}>{gettext("See the forecast")}</.button>
      </.panel>
      <.list
        :if={@bills != []}
        id="bills"
        title={gettext("Bills and subscriptions")}
        plans={@bills}
        yearly={yearly(@bills)}
      />
      <.list
        :if={@paychecks != []}
        id="paychecks"
        title={gettext("Paychecks and other money in")}
        plans={@paychecks}
        yearly={yearly(@paychecks)}
      />
      <.panel :if={@plans != []} title={gettext("Calendar")} id="calendar">
        <:aside>
          <nav class="months" aria-label={gettext("Months")}>
            <.button patch={~p"/bills?month=#{to_string(@before)}"} data-shortcut="p">{gettext(
              "Month before"
            )}</.button>
            <b aria-live="polite">{Net.period(@month)}</b>
            <.button patch={~p"/bills?month=#{to_string(@next)}"} data-shortcut="n">{gettext(
              "Month after"
            )}</.button>
          </nav>
        </:aside>
        <Recurring.calendar plans={@plans} period={@month} today={@today} />
      </.panel>
      <.panel :if={@dismissed != []} title={gettext("Not recurring, as you said")}>
        <Recurring.rows id="dismissed" plans={@dismissed} />
      </.panel>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :plans, :list, required: true
  attr :yearly, :list, required: true

  defp list(assigns) do
    ~H"""
    <.panel title={@title}>
      <:aside>
        <span class="sides">
          <span :for={{currency, sum} <- @yearly}>
            <.amount value={sum} currency={currency} /> {gettext("a year")}
          </span>
          <span :if={@yearly != [] && Enum.any?(@plans, &(not &1.account.counted))}>
            {gettext("in your own totals")}
          </span>
        </span>
      </:aside>
      <Recurring.rows id={@id} plans={@plans} />
    </.panel>
    """
  end
end
