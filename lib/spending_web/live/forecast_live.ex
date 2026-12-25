defmodule SpendingWeb.ForecastLive do
  @moduledoc """
  What each of the User's Accounts may come to in the next 12 months, one of them as a
  chart, and trying a one-off cost or money coming in there. What is tried is only in this open
  page, and gone once it is closed.
  """
  use SpendingWeb, :live_view
  alias Spending.{Account, Forecast, ForecastPlan, Money, OneOff}
  alias SpendingWeb.Chart

  @impl true
  def mount(_params, _session, socket) do
    forecasts = Forecast.list(socket.assigns.current_user)

    {:ok,
     assign(socket,
       page_title: gettext("Forecast"),
       forecasts: forecasts,
       tried: forecasts,
       one_off: nil
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    forecasts = socket.assigns.forecasts
    chosen = Enum.find(forecasts, List.first(forecasts), &(&1.account.id == params["account"]))
    id = chosen && chosen.account.id

    # What was tried stays when another Account is looked at.
    typed = if form = socket.assigns[:form], do: form.params, else: %{}
    typed = if socket.assigns.one_off, do: typed, else: Map.put(typed, "account_id", id)

    {:noreply, socket |> assign(:chosen, id) |> put_form(Forecast.change(forecasts, typed))}
  end

  @impl true
  def handle_event("try", %{"one_off" => params}, socket) do
    case Forecast.try_out(socket.assigns.forecasts, params) do
      {:ok, one_off, tried} ->
        {:noreply,
         socket
         |> assign(one_off: one_off, tried: tried)
         |> put_form(Forecast.change(socket.assigns.forecasts, params))
         |> push_patch(to: path(one_off.account_id))}

      {:error, changeset} ->
        {:noreply, put_form(socket, changeset)}
    end
  end

  def handle_event("clear", _params, socket) do
    %{forecasts: forecasts, chosen: id} = socket.assigns

    {:noreply,
     socket
     |> assign(one_off: nil, tried: forecasts)
     |> put_form(Forecast.change(forecasts, %{"account_id" => id}))}
  end

  # What is tried stays, unless its Account is gone.
  def refresh(socket) do
    forecasts = Forecast.list(socket.assigns.current_user)

    chosen =
      Enum.find(forecasts, List.first(forecasts), &(&1.account.id == socket.assigns.chosen))

    form = socket.assigns.form

    {one_off, tried} =
      with %{} <- socket.assigns.one_off,
           {:ok, one_off, tried} <- Forecast.try_out(forecasts, form.params) do
        {one_off, tried}
      else
        _ -> {nil, forecasts}
      end

    assign(socket,
      forecasts: forecasts,
      chosen: chosen && chosen.account.id,
      one_off: one_off,
      tried: tried
    )
  end

  defp put_form(socket, changeset), do: assign(socket, :form, to_form(changeset, id: "one-off"))

  defp path(account_id), do: ~p"/forecast?account=#{account_id}"

  @impl true
  def render(assigns) do
    assigns =
      assign(assigns,
        now: Enum.find(assigns.forecasts, &(&1.account.id == assigns.chosen)),
        shown: Enum.find(assigns.tried, &(&1.account.id == assigns.chosen))
      )

    ~H"""
    <Layouts.app page={:forecast} title={@page_title}>
      <.panel :if={@forecasts == []} title={gettext("Forecast")}>
        <p>{gettext("There is no money to show yet.")}</p>
        <.outside />
      </.panel>
      <.panel
        :if={@shown}
        id="forecast"
        title={gettext("%{account} in the next 12 months", account: Account.label(@shown.account))}
      >
        <:aside><span class="tag">{gettext("Estimate")}</span></:aside>
        <.chart now={@now} shown={@shown} one_off={tried_in(@one_off, @shown)} />
        <.made_of forecast={@now} />
      </.panel>
      <.panel :if={@forecasts != []} title={gettext("Your Accounts")}>
        <:aside><span class="tag">{gettext("Estimate")}</span></:aside>
        <ul class="rows costs" id="forecasts">
          <li
            :for={forecast <- @tried}
            :key={forecast.account.id}
            id={"forecast-#{forecast.account.id}"}
          >
            <.link
              patch={path(forecast.account.id)}
              aria-current={forecast.account.id == @chosen && "true"}
            >
              <span>
                <b class="name">{Account.label(forecast.account)}</b>
                <small :if={forecast.below} class="missed">{warning(forecast)}</small>
                <small :if={!Account.owing?(forecast.account)}>
                  {gettext("Lowest around %{day}: %{amount}",
                    day: day(elem(forecast.lowest, 0)),
                    amount: Money.format(elem(forecast.lowest, 1), forecast.account.currency)
                  )}
                </small>
              </span>
              <span class="cost">
                <.balance account={%{forecast.account | balance: ending(forecast)}} />
                <small>{gettext("in 12 months")}</small>
              </span>
            </.link>
          </li>
        </ul>
        <.outside />
      </.panel>
      <.panel
        :if={@forecasts != []}
        title={gettext("Try a one-off cost or money coming in")}
        class="form"
      >
        <p>{gettext("See what it would change. It isn't saved, and is gone when you leave.")}</p>
        <.form for={@form} phx-submit="try">
          <.input
            field={@form[:way]}
            type="radio"
            label={gettext("What it is")}
            options={[{gettext("A cost"), "cost"}, {gettext("Money coming in"), "credit"}]}
          />
          <.input
            field={@form[:amount_text]}
            label={gettext("Amount")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input field={@form[:date]} type="date" label={gettext("When")} />
          <.input
            field={@form[:account_id]}
            type="select"
            label={gettext("Account")}
            options={for f <- @forecasts, do: {option(f.account), f.account.id}}
          />
          <div class="actions">
            <.button type="submit">{gettext("Try it")}</.button>
            <.button :if={@one_off} type="button" phx-click="clear">
              {gettext("Go back to without it")}
            </.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end

  defp option(account), do: "#{Account.label(account)} (#{Money.name(account.currency)})"

  defp tried_in(%{account_id: id} = one_off, %{account: %{id: id}}), do: one_off
  defp tried_in(_, _), do: nil

  defp ending(forecast), do: forecast.days |> List.last() |> elem(1)

  attr :now, ForecastPlan, required: true, doc: "without what is tried"
  attr :shown, ForecastPlan, required: true
  attr :one_off, OneOff, default: nil

  defp chart(assigns) do
    days =
      if assigns.one_off,
        do: ForecastPlan.days_to_show([assigns.shown, assigns.now], [assigns.one_off.date]),
        else: ForecastPlan.days_to_show([assigns.shown])

    assigns = assign(assigns, days: days, currency: assigns.shown.account.currency)

    ~H"""
    <p :if={@shown.below} class="missed">{warning(@shown)}</p>
    <div role="status">
      <p :if={@one_off} class="tried">
        <span><i></i>{tried(@one_off, @currency)}</span>
        <span><i class="without"></i>{gettext("Without it")}</span>
      </p>
    </div>
    <Chart.line
      id="forecast-chart"
      title={
        gettext("Estimate of %{account} in the next 12 months",
          account: Account.label(@shown.account)
        )
      }
      points={ForecastPlan.on(@shown, @days)}
      compared={if @one_off, do: ForecastPlan.on(@now, @days), else: []}
      names={[gettext("With it"), gettext("Without it")]}
      currency={@currency}
      estimate
    />
    """
  end

  defp tried(one_off, currency) do
    values = [amount: Money.format(one_off.amount, currency), day: day(one_off.date)]

    if one_off.way == :cost,
      do: gettext("With a cost of %{amount} on %{day}", values),
      else: gettext("With %{amount} coming in on %{day}", values)
  end

  defp warning(%{below: today, today: today}), do: gettext("It is below zero now.")

  defp warning(%{below: below}),
    do: gettext("It may go below zero around %{day}.", day: day(below))

  attr :forecast, ForecastPlan, required: true

  # What it is an estimate from
  defp made_of(assigns) do
    ~H"""
    <p>
      {gettext("This is an estimate, from what is in the Account now and what usually happens there:")}
    </p>
    <ul id="made-of">
      <li>
        <.link navigate={~p"/bills"}>
          {ngettext(
            "One bill or paycheck that repeats",
            "%{count} bills and paychecks that repeat",
            length(@forecast.plans)
          )}
        </.link>
      </li>
      <li>{typical(@forecast)}</li>
    </ul>
    """
  end

  defp typical(%{typical: nil}),
    do: gettext("Nothing else yet: what is typical shows once there are 30 days of Transactions")

  defp typical(%{typical: typical, account: %{currency: currency}}) do
    amount = Money.format(Decimal.abs(typical), currency)

    if Decimal.positive?(typical),
      do:
        gettext(
          "Everything else that comes and goes: typically %{amount} in 30 days more in than out",
          amount: amount
        ),
      else:
        gettext(
          "Everything else that comes and goes: typically %{amount} in 30 days more out than in",
          amount: amount
        )
  end

  defp outside(assigns) do
    ~H"""
    <p>
      {gettext(
        "Loans and investments have no forecast, and neither has an Account that you leave out of your totals."
      )}
    </p>
    """
  end
end
