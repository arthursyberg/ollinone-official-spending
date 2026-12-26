defmodule SpendingWeb.MonthCircle do
  @moduledoc """
  The month as a circle of days around Left to Spend, from a `Spending.LeftToSpendPlan`,
  drawn as `docs/look.md` says. The middle opens the sum behind it: it sends `"sum"`. The
  drawing is hidden from screen readers, as a table that anyone can open says the same.
  """
  use SpendingWeb, :html
  alias Spending.{LeftToSpendPlan, Locale, Money, RecurringPlan}
  alias SpendingWeb.{Recurring, Selection}

  # Around a middle of 300, 300: where bars start, how long one of the daily amount is,
  # and the shortest and longest there are
  @inner 158
  @even 54
  @least 7.0
  @most 116.0

  attr :plan, LeftToSpendPlan, required: true
  attr :bills, :list, required: true, doc: "from `Spending.Recurring.list/1`"
  attr :today, Date, required: true
  attr :open, :boolean, required: true, doc: "whether the sum is shown"

  def month_circle(assigns) do
    %{plan: plan, today: today} = assigns
    bills = bills(assigns.bills, plan)
    step = 360 / Enum.count(plan.month)

    days =
      for {day, n} <- Enum.with_index(plan.month) do
        draw(plan, day, today, Float.round(n * step, 2), bills[day] || [])
      end

    {label, amount, note} = says(plan)

    assigns =
      assign(assigns,
        days: days,
        label: label,
        amount: amount,
        note: note,
        # As wide as fits in the middle, in hundredths of the drawing's width
        size: Float.round(min(11.7, 54 / String.length(amount)), 2),
        dotted: @inner + @even,
        limit: if(Decimal.positive?(plan.even), do: brief_down(plan.even, plan.currency))
      )

    ~H"""
    <div class="month-circle" data-picture data-roving>
      <svg viewBox="10 10 580 580" role="group" aria-label={gettext("Days of the month")}>
        <circle class="shade" cx="306" cy="306" r="146" aria-hidden="true" />
        <circle class="disc" cx="300" cy="300" r="146" aria-hidden="true" />
        <circle :if={@limit} class="dotted" cx="300" cy="300" r={@dotted} aria-hidden="true" />
        <g :for={{day, index} <- Enum.with_index(@days)} transform={"rotate(#{day.angle} 300 300)"}>
          <.link
            navigate={day.path}
            class="day"
            tabindex={if(index == 0, do: "0", else: "-1")}
            data-picture-item
            data-tip={day.title}
            aria-label={day.title}
          >
            <title>{day.title}</title>
            <rect class="target" x="286" y="26" width="28" height="118" />
            <rect
              class={["spent", day.kind]}
              x="289.5"
              y={142 - day.length}
              width="21"
              height={day.length}
              rx="3"
            />
          </.link>
        </g>
        <text
          :for={day <- @days}
          :if={day.cut}
          class="cut"
          x={day.cut.x}
          y={day.cut.y}
          aria-hidden="true"
        >
          {day.cut.text}
        </text>
        <.link
          :for={day <- @days}
          :if={day.bills != []}
          navigate={bill_path(day.bills)}
          class="bill"
          tabindex="-1"
          data-picture-item
          data-tip={names(day.bills)}
          aria-label={names(day.bills)}
        >
          <title>{names(day.bills)}</title>
          <circle cx={day.sign.x} cy={day.sign.y} r="14" />
          <text :if={length(day.bills) > 1} x={day.sign.x} y={day.sign.y + 4.5}>
            {length(day.bills)}
          </text>
          <g
            :if={match?([_], day.bills)}
            transform={"translate(#{day.sign.x - 8} #{day.sign.y - 8}) scale(0.667)"}
          >
            <SpendingWeb.Components.paths name={Recurring.icon_of(hd(day.bills).plan)} />
          </g>
        </.link>
        <g :for={day <- @days} :if={day.pill} class="now" aria-hidden="true">
          <rect
            x={day.pill.x - day.pill.width / 2}
            y={day.pill.y - 12}
            width={day.pill.width}
            height="24"
            rx="12"
          />
          <text x={day.pill.x} y={day.pill.y + 4.5}>{day.pill.text}</text>
        </g>
      </svg>
      <button
        type="button"
        id="left"
        phx-click="sum"
        aria-expanded={to_string(@open)}
        aria-controls="left-sum"
      >
        <span>{@label}</span>
        <span class="big" style={"font-size: max(9.5px, #{@size}cqw)"}>{@amount}</span>
        <span class="note">{@note}</span>
        <small>
          {if @plan.ended, do: gettext("See the sum"), else: gettext("An estimate. See the sum")}
        </small>
      </button>
      <div class="picture-tip" aria-live="polite" hidden>
        <span data-tip-text></span>
        <a class="picture-tip-link button" hidden>{gettext("Open")}</a>
      </div>
    </div>
    <div class="month-legend">
      <span :if={@limit}>
        <i class="ok"></i>{gettext("Up to %{amount} a day", amount: @limit)}
      </span>
      <span><i class="over"></i>{gettext("Over")}</span>
      <span :if={@plan.days > 0}><i class="fut"></i>{gettext("Days still to come")}</span>
    </div>
    <div id="left-sum" hidden={!@open}><.sum :if={@open} plan={@plan} today={@today} /></div>
    <details id="left-days" class="days" phx-mounted={JS.ignore_attributes("open")}>
      <summary>{gettext("The days as a table")}</summary>
      <table class="numbers">
        <thead>
          <tr>
            <th scope="col">{gettext("Day")}</th>
            <th scope="col">{gettext("Everyday spending")}</th>
            <th scope="col">{gettext("Bills")}</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={day <- @days} data-day={day.day} class={day.kind}>
            <th scope="row">{short(day.day)}</th>
            <td>
              <.link :if={day.kind != "fut"} navigate={day.path}><.amount
                value={day.amount}
                currency={@plan.currency}
              /></.link>
              <span :if={day.kind == "over"} class="is-over">{gettext("over")}</span>
              <span :if={day.kind == "fut"}>{gettext("still to come")}</span>
            </td>
            <td>
              <.link :for={bill <- day.bills} navigate={Recurring.path(bill.plan)}>
                {bill.plan.name}
                <.amount value={Decimal.abs(bill.amount)} currency={@plan.currency} />
              </.link>
            </td>
          </tr>
        </tbody>
      </table>
    </details>
    """
  end

  # The label, the amount and a line under it
  defp says(plan) do
    over = Decimal.negative?(plan.left)
    to_go = gettext("Today is the last day")

    label =
      cond do
        plan.ended and over -> gettext("Went over by")
        plan.ended -> gettext("Left over")
        over -> gettext("This month is over by")
        true -> gettext("Left to spend")
      end

    note =
      cond do
        plan.ended ->
          gettext("This month has ended")

        plan.days == 0 ->
          to_go

        over ->
          ngettext("with 1 day to go", "with %{count} days to go", plan.days)

        true ->
          ngettext("%{amount} for 1 day", "%{amount} a day for %{count} days", plan.days,
            amount: brief_down(plan.daily, plan.currency)
          )
      end

    {label, middle(plan), note}
  end

  @doc "The amount in the middle, never more than there is."
  def middle(%{left: left, currency: currency}) do
    if Decimal.negative?(left),
      do: Money.brief(Decimal.abs(left), currency, :up),
      else: brief_down(left, currency)
  end

  defp brief_down(amount, currency), do: Money.brief(amount, currency, :down)

  defp draw(plan, day, today, angle, bills) do
    amount = plan.everyday[day] || Decimal.new(0)

    kind =
      cond do
        Date.after?(day, today) -> "fut"
        Decimal.gt?(amount, plan.even) -> "over"
        true -> "ok"
      end

    wanted = wanted(kind, amount, plan)
    length = wanted |> min(@most) |> max(@least) |> Float.round(1)
    written = Money.format(amount, plan.currency)
    cut = kind != "fut" and wanted > @most
    now = day == today
    # A bill of today goes outside the word for it.
    sign = @inner + length + if(now, do: 68, else: 20)

    %{
      day: day,
      kind: kind,
      amount: amount,
      angle: angle,
      length: length,
      bills: bills,
      path: behind(plan, day, kind),
      title:
        if(kind == "fut",
          do: gettext("%{day}: still to come", day: short(day)),
          else: gettext("%{day}: %{amount} spent", day: short(day), amount: written)
        ),
      sign: point(angle, max(sign, 185), 14),
      pill: if(now, do: pill(angle, length, if(cut, do: Money.brief(amount, plan.currency)))),
      cut:
        if(cut and not now,
          do:
            angle
            |> beside(bills != [])
            |> point(@inner + @most + 14, 30)
            |> Map.update!(:y, &(&1 + 4))
            |> Map.put(:text, Money.brief(amount, plan.currency))
        )
    }
  end

  # How long the bar would be if there were room. Only for drawing.
  defp wanted("fut", _, plan),
    do: if(plan.daily && Decimal.positive?(plan.daily), do: @even * 1.0, else: 0.0)

  defp wanted(_, amount, plan) do
    cond do
      Decimal.equal?(amount, 0) ->
        0.0

      Decimal.positive?(plan.even) ->
        amount |> Decimal.div(plan.even) |> Decimal.to_float() |> min(1.0e6) |> Kernel.*(@even)

      # Without a daily amount, the largest day is the scale.
      true ->
        most = plan.everyday |> Map.values() |> Enum.reduce(&Decimal.max/2)
        amount |> Decimal.div(most) |> Decimal.to_float() |> Kernel.*(@most)
    end
  end

  defp pill(angle, length, nil),
    do:
      angle |> point(@inner + length + 33, 29) |> Map.merge(%{width: 58, text: gettext("Today")})

  defp pill(angle, length, amount) do
    text = gettext("Today, %{amount}", amount: amount)
    width = 24 + 7 * String.length(text)
    angle |> point(@inner + length + 16, width / 2) |> Map.merge(%{width: width, text: text})
  end

  # Its amount goes next to a bar that has a bill at its end, or no room there, as those
  # to the left and right have.
  defp beside(angle, bill?),
    do: if(bill? or abs(:math.sin(angle * :math.pi() / 180)) > 0.96, do: angle - 6, else: angle)

  # At that angle from the top, and as far from the middle, but inside the drawing
  defp point(angle, far, half) do
    turn = angle * :math.pi() / 180
    keep = fn at, half -> at |> max(half) |> min(600 - half) |> Float.round(1) end

    %{
      x: keep.(300 + far * :math.sin(turn), half * 1.0),
      y: keep.(300 - far * :math.cos(turn), 14.0)
    }
  end

  defp behind(plan, day, "fut"),
    do: Selection.path(%{period: Date.range(day, day), currency: plan.currency})

  defp behind(plan, day, _),
    do:
      Selection.path(%{
        period: Date.range(day, day),
        currency: plan.currency,
        way: :out,
        moved: false,
        everyday: true
      })

  # Those that came in the month and those still expected, by day
  defp bills(plans, %{month: month, currency: currency}) do
    for plan <- plans,
        plan.account.counted and plan.account.currency == currency,
        not RecurringPlan.paycheck?(plan),
        {day, amount} <-
          for(row <- plan.rows, row.date in month, do: {row.date, row.amount}) ++
            for(day <- RecurringPlan.days(plan, month.first, month.last), do: {day, plan.amount}) do
      {day, %{plan: plan, amount: amount}}
    end
    |> Enum.sort_by(fn {_, bill} -> bill.plan.name end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp bill_path([bill]), do: Recurring.path(bill.plan)
  defp bill_path(_), do: ~p"/bills"
  defp names(bills), do: Enum.map_join(bills, ", ", & &1.plan.name)
  defp short(day), do: Locale.short_day(day)

  attr :plan, LeftToSpendPlan, required: true
  attr :today, Date, required: true

  defp sum(%{plan: plan} = assigns) do
    behind = %{period: plan.month, currency: plan.currency, moved: false}
    minus = &Decimal.negate/1

    assigns =
      assign(assigns,
        lines:
          [
            {:in, gettext("Came in"), plan.in, Selection.path(Map.put(behind, :way, :in))},
            !plan.ended &&
              {:paychecks, gettext("Paychecks still expected"), plan.paychecks, ~p"/bills"},
            {:spent, gettext("Spent"), minus.(plan.spent),
             Selection.path(Map.put(behind, :way, :out))},
            !plan.ended &&
              {:bills, gettext("Bills still expected"), minus.(plan.bills), ~p"/bills"},
            !plan.ended &&
              {:savings, gettext("For your Goals this month"), minus.(plan.savings), ~p"/goals"}
          ]
          |> Enum.filter(& &1)
      )

    ~H"""
    <table class="numbers">
      <caption class="sr-only">{gettext("The sum")}</caption>
      <tbody>
        <tr :for={{part, name, amount, path} <- @lines} data-part={part}>
          <th scope="row"><.link navigate={path}>{name}</.link></th>
          <td><.amount value={amount} currency={@plan.currency} signed /></td>
        </tr>
      </tbody>
      <tfoot>
        <tr data-part="left">
          <th scope="row">
            {if @plan.ended, do: gettext("Left over"), else: gettext("Left to spend")}
          </th>
          <td><.amount value={@plan.left} currency={@plan.currency} /></td>
        </tr>
      </tfoot>
    </table>
    <p>
      {gettext("What moved between your own Accounts isn't in it.")}
      <span :if={!@plan.ended}>
        {gettext(
          "It is an estimate, as bills and paychecks may come to something else. What is left at the end isn't carried over to the next month."
        )}
      </span>
    </p>
    """
  end
end
