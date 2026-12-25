defmodule SpendingWeb.Recurring do
  @moduledoc """
  How Recurring Transactions are drawn, for any page: `coming_up/1`, the next ones along
  a path, and `calendar/1`, a month of them. Both take what `Spending.Recurring.list/1`
  gives.
  """
  use SpendingWeb, :html
  alias Spending.{Account, Locale, Money, RecurringPlan, Transaction}

  @shown 6

  def cadence(:weekly), do: gettext("Every week")
  def cadence(:biweekly), do: gettext("Every two weeks")
  def cadence(:monthly), do: gettext("Every month")
  def cadence(:two_monthly), do: gettext("Every two months")
  def cadence(:quarterly), do: gettext("Every three months")
  def cadence(:half_yearly), do: gettext("Every six months")
  def cadence(:yearly), do: gettext("Every year")

  @doc "Where one is shown, by its newest Transaction."
  def path(plan), do: ~p"/bills/#{plan.transaction}"

  @doc "The next bills and paychecks along a dotted path, each leading to its page."
  attr :plans, :list, required: true
  attr :today, Date, required: true

  def coming_up(assigns) do
    coming = RecurringPlan.coming(assigns.plans, @shown)

    # Amounts in different currencies have no common scale.
    most =
      coming
      |> Enum.group_by(fn {_, plan} -> plan.account.currency end, &size(elem(&1, 1)))
      |> Map.new(fn {currency, sizes} -> {currency, Enum.max(sizes)} end)

    assigns = assign(assigns, coming: coming, most: most, count: length(coming))

    ~H"""
    <div class="coming-up" id="coming-up">
      <svg viewBox={"0 0 #{@count * 100} 100"} preserveAspectRatio="none" aria-hidden="true">
        <path d={wave(@count)} />
      </svg>
      <ol>
        <li
          :for={{day, plan} <- @coming}
          :key={{day, plan.transaction.id}}
          id={"coming-#{day}-#{plan.transaction.id}"}
        >
          <.link navigate={path(plan)}>
            <span class="spot">
              <span
                class={["circle", RecurringPlan.paycheck?(plan) && "in"]}
                style={"width: #{width(plan, @most)}px"}
              >
                <.icon name={icon_of(plan)} size={24} />
              </span>
            </span>
            <span class="what">{plan.name}, {short_day(day, @today)}</span>
            <.amount value={plan.amount} currency={plan.account.currency} signed />
          </.link>
        </li>
      </ol>
    </div>
    """
  end

  defp wave(count) do
    waves =
      for n <- 0..(count - 1) do
        up = if rem(n, 2) == 0, do: 8, else: 92
        " Q#{n * 100 + 50} #{up} #{n * 100 + 100} 50"
      end

    "M0 50" <> Enum.join(waves)
  end

  # Only for drawing: the circle's area grows with the amount.
  defp size(plan), do: plan.amount |> Decimal.abs() |> Decimal.to_float() |> :math.sqrt()
  defp width(plan, most), do: round(46 + 48 * size(plan) / most[plan.account.currency])

  @doc "The icon of its Category, for `icon` or `Components.paths`: one that just came has none yet."
  def icon_of(plan) do
    case Transaction.category(plan.transaction) do
      nil -> "calendar"
      category -> category.icon
    end
  end

  # The year only where it isn't this one
  defp short_day(%{year: year} = day, %{year: year}), do: Locale.short_day(day)
  defp short_day(day, _), do: day(day)

  @doc "A period as weeks, with what came and what is expected on each day."
  attr :plans, :list, required: true
  attr :period, :any, required: true, doc: "a `Date.Range`"
  attr :today, Date, required: true

  def calendar(%{period: period} = assigns) do
    start = Date.beginning_of_week(period.first, Locale.week_start())

    weeks =
      start
      |> Date.range(Date.end_of_week(period.last, Locale.week_start()))
      |> Enum.chunk_every(7)

    assigns = assign(assigns, weeks: weeks, items: items(assigns.plans, period))

    ~H"""
    <table class="calendar">
      <thead>
        <tr>
          <th :for={day <- hd(@weeks)} scope="col">{Locale.weekday(day)}</th>
        </tr>
      </thead>
      <tbody>
        <tr :for={week <- @weeks}>
          <td
            :for={day <- week}
            data-day={day in @period && day}
            class={[day not in @period && "outside", day == @today && "today"]}
          >
            <p :if={day in @period}>
              <time datetime={day}>
                {if day.day == 1 or day == @period.first,
                  do: Locale.short_day(day),
                  else: day.day}
              </time>
              <b :if={day == @today}>{gettext("Today")}</b>
            </p>
            <.link
              :for={{came, plan, amount} <- @items[day] || []}
              navigate={path(plan)}
              class={[came && "came", Decimal.positive?(amount) && "in"]}
            >
              <span :if={came}>
                <.icon name="check" size={14} /><span class="sr-only">{gettext("Came:")}</span>
              </span>
              <span>{plan.name}</span>
              <.amount value={amount} currency={plan.account.currency} signed />
            </.link>
          </td>
        </tr>
      </tbody>
    </table>
    """
  end

  # By day: whether it came, which one it is, and how much
  defp items(plans, period) do
    came =
      for plan <- plans,
          row <- plan.rows,
          row.date in period,
          do: {row.date, {true, plan, row.amount}}

    expected =
      for plan <- plans,
          day <- RecurringPlan.days(plan, period.first, period.last),
          do: {day, {false, plan, plan.amount}}

    (came ++ expected)
    |> Enum.sort_by(fn {_, {_, plan, _}} -> plan.name end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc "What there is to know about one besides its numbers."
  attr :plan, RecurringPlan, required: true

  def notes(assigns) do
    ~H"""
    <small :if={@plan.missed} class="missed">
      {gettext("It was expected on %{day}, but hasn't come.", day: day(@plan.missed))}
    </small>
    <small :if={@plan.rise}>
      {gettext("Went up from %{from} to %{to} on %{day}.",
        from: Money.format(@plan.rise.from, @plan.account.currency),
        to: Money.format(@plan.rise.to, @plan.account.currency),
        day: day(@plan.rise.on)
      )}
    </small>
    """
  end

  @doc "Several as rows, each leading to its page."
  attr :plans, :list, required: true
  attr :id, :string, required: true

  def rows(assigns) do
    ~H"""
    <ul class="rows costs" id={@id}>
      <li :for={plan <- @plans} :key={plan.transaction.id} id={"#{@id}-#{plan.transaction.id}"}>
        <.link navigate={path(plan)}>
          <span>
            <b class="name">{plan.name}</b>
            <small>
              <span class="every">{cadence(plan.cadence)}</span>, <span class="next">{gettext("next on %{day}", day: day(plan.next))}</span>, {Account.label(
                plan.account
              )}
            </small>
            <.notes plan={plan} />
          </span>
          <span :if={plan.new} class="tag">{gettext("New")}</span>
          <.category
            :if={category = Transaction.category(plan.transaction)}
            category={category}
          />
          <span class="cost">
            <.amount class="each" value={plan.amount} currency={plan.account.currency} signed />
            <small class="yearly">
              <.amount value={Decimal.abs(plan.yearly)} currency={plan.account.currency} />
              {gettext("a year")}
            </small>
          </span>
        </.link>
      </li>
    </ul>
    """
  end
end
