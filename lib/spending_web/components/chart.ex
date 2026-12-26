defmodule SpendingWeb.Chart do
  @moduledoc """
  Charts, drawn here as SVG in the look of `docs/look.md`. A script is never needed:
  what a chart says of the place under the mouse is in it from the start. Its text
  form is a table that anyone can open, so the drawing itself is hidden from screen
  readers.
  """
  use SpendingWeb, :html
  alias Spending.{Category, Money, Report}
  alias SpendingWeb.{CategoryIcons, Selection}

  @width 1320
  @height 300
  # What the plot leaves free for the scales
  @left 90
  @right 20
  @top 16
  @bottom 38
  @tip 190

  @doc """
  An amount over time, as a line. `points` are at least two `{date, amount}`, the
  oldest first. `path` gives what is behind one, such as `SpendingWeb.Selection.path/1`,
  from the date before it (nil for the first) and its own.

  An `estimate` is a broken line. `compared` is a second, thin line on the same dates,
  such as what would be otherwise. Say on the page which is which.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true, doc: "what it shows, for screen readers"
  attr :points, :list, required: true
  attr :currency, :string, required: true
  attr :path, :any, default: nil
  attr :estimate, :boolean, default: false
  attr :compared, :list, default: [], doc: "as `points`"
  attr :names, :list, default: [], doc: "for the table: what `points` and `compared` are"

  def line(assigns) do
    {marks, ticks, dates, y} = draw(assigns.points, assigns.path, assigns.compared)
    most = Enum.max_by(ticks, fn {amount, _} -> abs(Decimal.to_float(amount)) end) |> elem(0)

    assigns =
      assign(assigns,
        marks: marks,
        ticks: ticks,
        dates: dates,
        most: most,
        line: Enum.map_join(marks, " ", &"#{&1.x},#{&1.y}"),
        second:
          marks
          |> Enum.zip(assigns.compared)
          |> Enum.map_join(" ", fn {mark, {_, amount}} -> "#{mark.x},#{y.(amount)}" end),
        last: List.last(marks),
        width: @width,
        height: @height,
        left: @left,
        right: @width - @right,
        top: @top,
        bottom: @height - @bottom,
        tip: @tip
      )

    ~H"""
    <figure
      id={@id}
      class={["chart", @estimate && "estimate"]}
      aria-label={@title}
      data-picture
      data-roving
    >
      <div class="chart-scroll">
        <svg viewBox={"0 0 #{@width} #{@height}"} role="group" aria-label={@title}>
          <g aria-hidden="true">
            <g :for={{amount, y} <- @ticks}>
              <line
                class={["grid", Decimal.equal?(amount, 0) && "zero"]}
                x1={@left}
                x2={@right}
                y1={y}
                y2={y}
              />
              <text x={@left - 10} y={y + 5} text-anchor="end">
                {Money.short(amount, @currency, @most)}
              </text>
            </g>
            <text :for={{date, x, anchor} <- @dates} x={x} y={@height - 10} text-anchor={anchor}>
              {day(date)}
            </text>
            <polyline :if={@compared != []} class="second" points={@second} />
            <polyline class="outline" points={@line} />
            <polyline class="line" points={@line} />
            <circle class="end" cx={@last.x} cy={@last.y} r="7" />
          </g>
          <.place
            :for={{mark, index} <- Enum.with_index(@marks)}
            path={mark.path}
            tabindex={if(index == 0, do: "0", else: "-1")}
            tip={"#{day(mark.date)}: #{Money.format(mark.amount, @currency)}"}
            label={"#{day(mark.date)}: #{Money.format(mark.amount, @currency)}"}
          >
            <rect class="target" x={mark.from} y={@top} width={mark.width} height={@bottom - @top} />
            <g class="tip" aria-hidden="true">
              <line x1={mark.x} x2={mark.x} y1={@top} y2={@bottom} />
              <circle class="end" cx={mark.x} cy={mark.y} r="7" />
              <rect x={mark.tip} y={@top} width={@tip} height="58" />
              <text class="value" x={mark.tip + 12} y={@top + 25}>
                {Money.format(mark.amount, @currency)}
              </text>
              <text x={mark.tip + 12} y={@top + 46}>{day(mark.date)}</text>
            </g>
          </.place>
        </svg>
      </div>
      <.picture_tip />
      <details id={"#{@id}-table"} phx-mounted={JS.ignore_attributes("open")}>
        <summary>{gettext("As a table")}</summary>
        <div class="table-scroll">
          <table>
            <thead>
              <tr>
                <th scope="col">{gettext("Day")}</th>
                <th :if={@compared == []} scope="col">{gettext("Amount")}</th>
                <th :for={name <- @names} :if={@compared != []} scope="col">{name}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={{mark, n} <- @marks |> Enum.with_index() |> Enum.reverse()}>
                <th scope="row">
                  <.link :if={mark.path} navigate={mark.path}>{day(mark.date)}</.link>
                  <span :if={!mark.path}>{day(mark.date)}</span>
                </th>
                <td><.amount value={mark.amount} currency={@currency} /></td>
                <td :if={@compared != []}>
                  <.amount value={@compared |> Enum.at(n) |> elem(1)} currency={@currency} />
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </details>
    </figure>
    """
  end

  @doc """
  Money in and out by month, side by side on one scale, from the `months` of a
  `Spending.Report`. As in `SpendingWeb.Net`, what moved between Accounts is apart.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :months, :list, required: true
  attr :currency, :string, required: true

  def months(assigns) do
    amounts = for m <- assigns.months, part <- [m.now.in.all, m.now.out.all], do: part
    ticks = ticks([Decimal.new(0) | amounts])
    most = List.last(ticks)
    bottom = @height - @bottom
    y = &(bottom - (bottom - @top) * Decimal.to_float(Decimal.div(&1, most)))
    step = (@width - @left - @right) / length(assigns.months)
    # Two bars, with a little room between months
    bar = min(step * 0.38, 44)
    # As many names as there is room for
    every = ceil(length(assigns.months) / 12)

    marks =
      for {month, n} <- Enum.with_index(assigns.months) do
        from = @left + n * step
        middle = from + step / 2

        bars =
          for {way, x} <- [in: middle - bar, out: middle],
              part = Map.fetch!(month.now, way),
              {class, low, high} <- [
                {to_string(way), Decimal.new(0), part.rest},
                {"moved", part.rest, part.all}
              ],
              not Decimal.equal?(low, high) do
            %{
              class: class,
              x: round1(x),
              y: round1(y.(high)),
              height: round1(max(y.(low) - y.(high), 1.0))
            }
          end

        %{
          row: month,
          bars: bars,
          path: Selection.path(month.selection),
          from: round1(from),
          middle: round1(middle),
          name: if(rem(n, every) == 0, do: month(month.name)),
          tip: round1(if(middle + step / 2 + @tip > @width, do: from - @tip, else: from + step))
        }
      end

    assigns =
      assign(assigns,
        marks: marks,
        ticks: for(tick <- ticks, do: {tick, round1(y.(tick))}),
        most: most,
        step: round1(step),
        bar: round1(bar),
        thin: step < 24,
        width: @width,
        height: @height,
        left: @left,
        right: @width - @right,
        top: @top,
        bottom: bottom,
        tip: @tip
      )

    ~H"""
    <figure id={@id} class="chart" aria-label={@title} data-picture data-roving>
      <.legend>
        <:key class="in">{gettext("In")}</:key>
        <:key class="out">{gettext("Out")}</:key>
        <:key class="moved">{gettext("Moved between Accounts")}</:key>
      </.legend>
      <div class="chart-scroll">
        <svg viewBox={"0 0 #{@width} #{@height}"} role="group" aria-label={@title}>
          <g aria-hidden="true">
            <g :for={{amount, y} <- @ticks}>
              <line
                class={["grid", Decimal.equal?(amount, 0) && "zero"]}
                x1={@left}
                x2={@right}
                y1={y}
                y2={y}
              />
              <text x={@left - 10} y={y + 5} text-anchor="end">
                {Money.short(amount, @currency, @most)}
              </text>
            </g>
            <g :for={mark <- @marks}>
              <rect
                :for={bar <- mark.bars}
                class={["column", bar.class, @thin && "thin"]}
                x={bar.x}
                y={bar.y}
                width={@bar}
                height={bar.height}
              />
              <text :if={mark.name} x={mark.middle} y={@height - 10} text-anchor="middle">
                {mark.name}
              </text>
            </g>
          </g>
          <.place
            :for={{mark, index} <- Enum.with_index(@marks)}
            path={mark.path}
            tabindex={if(index == 0, do: "0", else: "-1")}
            tip={month_tip(mark.row, @currency)}
            label={month_tip(mark.row, @currency)}
          >
            <rect class="target" x={mark.from} y={@top} width={@step} height={@bottom - @top} />
            <g class="tip" aria-hidden="true">
              <rect x={mark.tip} y={@top} width={@tip} height="96" />
              <text class="value" x={mark.tip + 12} y={@top + 24}>{month(mark.row.name)}</text>
              <text x={mark.tip + 12} y={@top + 45}>
                {gettext("In")} {Money.format(mark.row.now.in.all, @currency)}
              </text>
              <text x={mark.tip + 12} y={@top + 64}>
                {gettext("Out")} {Money.format(mark.row.now.out.all, @currency)}
              </text>
              <text x={mark.tip + 12} y={@top + 83}>
                {gettext("Net")} {Money.format(mark.row.now.net, @currency)}
              </text>
            </g>
          </.place>
        </svg>
      </div>
      <.picture_tip />
      <details id={"#{@id}-table"} phx-mounted={JS.ignore_attributes("open")}>
        <summary>{gettext("As a table")}</summary>
        <div class="table-scroll">
          <table>
            <thead>
              <tr>
                <th scope="col">{gettext("Month")}</th>
                <th scope="col">{gettext("In")}</th>
                <th scope="col">{gettext("Out")}</th>
                <th scope="col">{gettext("Net")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={mark <- @marks} data-month={mark.row.name.first}>
                <th scope="row"><.link navigate={mark.path}>{month(mark.row.name)}</.link></th>
                <td><.amount value={mark.row.now.in.all} currency={@currency} /></td>
                <td><.amount value={mark.row.now.out.all} currency={@currency} /></td>
                <td><.amount value={mark.row.now.net} currency={@currency} /></td>
              </tr>
            </tbody>
          </table>
        </div>
      </details>
    </figure>
    """
  end

  slot :key, required: true do
    attr :class, :string
  end

  defp legend(assigns) do
    ~H"""
    <p class="legend">
      <span :for={key <- @key}><i class={key.class}></i>{render_slot(key)}</span>
    </p>
    """
  end

  @doc """
  Categories or merchants of a `Spending.Report` as bars on one scale, each with its
  Net, and with a second bar for the period before if there is one. They are text, so
  they need no table. All go one `way`, in or out.
  """
  attr :rows, :list, required: true
  attr :way, :atom, required: true
  attr :currency, :string, required: true
  attr :before, :any, default: nil, doc: "the period before"

  def bars(assigns) do
    most =
      for(row <- assigns.rows, t <- [row.now, row.before], t, do: taken(t, assigns.way))
      |> Enum.reduce(&Decimal.max/2)

    assigns = assign(assigns, :most, most)

    ~H"""
    <ul class="bars">
      <li :for={row <- @rows} :key={bar_id(row, @way)} id={bar_id(row, @way)}>
        <.link navigate={Selection.path(row.selection)}>
          <span class="what"><.what row={row} /></span>
          <span class="bar" aria-hidden="true">
            <i :if={width(row.now, @way, @most)} style={width(row.now, @way, @most) <> fill(row)}></i>
          </span>
          <.amount value={row.now.net} currency={@currency} />
        </.link>
        <.link
          :if={row.before}
          class="before"
          navigate={Selection.path(%{row.selection | period: @before})}
        >
          <span class="bar" aria-hidden="true">
            <i
              :if={width(row.before, @way, @most)}
              class="moved"
              style={width(row.before, @way, @most)}
            ></i>
          </span>
          <span>
            <span class="sr-only">{gettext("Before:")}</span>
            <.amount value={row.before.net} currency={@currency} />
          </span>
          <small>{more(row, @currency)}</small>
        </.link>
      </li>
    </ul>
    """
  end

  # By what it leads to, as a Category or merchant may be in both ways and currencies.
  defp bar_id(row, way), do: "#{way}-#{:erlang.phash2(Selection.path(row.selection))}"

  attr :row, Report.Row, required: true

  defp what(%{row: %{name: "" <> _}} = assigns), do: ~H"{@row.name}"
  defp what(%{row: %{category: nil}} = assigns), do: ~H|<.no_category />|
  defp what(assigns), do: ~H|<.category category={@row.category} />|

  @doc "What stands for a Category where there is none."
  def no_category(assigns) do
    ~H"""
    <span class="category moved">{gettext("No Category")}</span>
    """
  end

  # In words, as a sign alone wouldn't say what it is of
  defp more(row, currency) do
    change = Report.change(row)
    amount = Money.format(Decimal.abs(change), currency)

    cond do
      Decimal.equal?(change, 0) ->
        gettext("the same")

      Report.way(row) == :in and Decimal.positive?(change) ->
        gettext("%{amount} more", amount: amount)

      Report.way(row) == :in ->
        gettext("%{amount} less", amount: amount)

      Decimal.positive?(change) ->
        gettext("%{amount} less", amount: amount)

      true ->
        gettext("%{amount} more", amount: amount)
    end
  end

  defp taken(totals, :in), do: Decimal.max(totals.net, 0)
  defp taken(totals, :out), do: totals.net |> Decimal.negate() |> Decimal.max(0)

  # Only for drawing. Nothing is drawn for nothing.
  defp width(totals, way, most) do
    amount = taken(totals, way)

    if Decimal.positive?(amount) do
      share = amount |> Decimal.mult(100) |> Decimal.div(most) |> Decimal.round(2)
      "width: #{Decimal.to_string(share, :normal)}%;"
    end
  end

  defp fill(%{name: "" <> _}), do: "background: var(--ok)"
  defp fill(%{category: nil}), do: "background: var(--track)"
  defp fill(%{category: category}), do: "background: var(--c#{category.color})"

  # The money-flow chart: where each side's names, bands and the middle are
  @flow_left 330
  @flow_middle 640
  @flow_most 340
  @flow_gap 10
  @flow_line 32

  @doc """
  Where money came from and where it went, from a `Spending.Report`: a band for each
  Category, as thick as its Net. What was left of it, or was taken from before, is a band
  too, so both sides come to the same.
  """
  attr :id, :string, required: true
  attr :title, :string, required: true
  attr :report, Report, required: true

  def flow(%{report: report} = assigns) do
    {came, went} =
      report.categories
      |> Enum.reject(&Decimal.equal?(&1.now.net, 0))
      |> Enum.split_with(&Decimal.positive?(&1.now.net))

    band = fn row ->
      %{
        category: row.category,
        amount: Decimal.abs(row.now.net),
        path: Selection.path(row.selection)
      }
    end

    net = report.rest.now.net
    rest_kind = if Decimal.negative?(net), do: :before, else: :left

    rest = %{
      category: rest_kind,
      amount: Decimal.abs(net),
      path: Selection.path(report.rest.selection)
    }

    came = came |> Enum.reverse() |> Enum.map(band)
    came = if Decimal.negative?(net), do: came ++ [rest], else: came
    went = Enum.map(went, band)
    went = if Decimal.positive?(net), do: went ++ [rest], else: went

    sum = fn bands ->
      for(b <- bands, do: Decimal.to_float(b.amount)) |> Enum.sum()
    end

    scale = @flow_most / max(max(sum.(came), sum.(went)), 0.01)
    {came, came_height} = lay_out(came, scale)
    {went, went_height} = lay_out(went, scale)
    height = max(came_height, went_height)
    thick = fn bands -> bands |> Enum.map(& &1.thick) |> Enum.sum() end
    middle = max(thick.(came), thick.(went))
    top = (height - middle) / 2

    assigns =
      assign(assigns,
        came: draw_bands(came, top, (height - came_height) / 2, :in),
        went: draw_bands(went, top, (height - went_height) / 2, :out),
        came_all: came,
        went_all: went,
        width: @width,
        height: round1(height + 4),
        middle: %{x: @flow_middle, y: round1(top), height: round1(middle)}
      )

    ~H"""
    <figure id={@id} class="chart flow" aria-label={@title} data-picture>
      <div class="chart-scroll">
        <svg viewBox={"0 -2 #{@width} #{@height}"} role="group" aria-label={@title}>
          <.place
            :for={band <- @came ++ @went}
            path={band.path}
            tip={"#{band_name(band)}: #{Money.format(band.amount, @report.currency)}"}
          >
            <title>{band_name(band)}: {Money.format(band.amount, @report.currency)}</title>
            <g aria-hidden="true">
              <path class="band" d={band.d} style={"fill: #{band_color(band)}"} />
              <g
                :if={icon = band_icon(band)}
                transform={"translate(#{band.icon_x} #{band.label_y - 13})"}
              >
                <rect width="26" height="26" style={"fill: #{band_color(band)}"} />
                <path
                  class="sign"
                  d={CategoryIcons.path(icon)}
                  transform="translate(3.4 3.4) scale(0.8)"
                />
              </g>
              <text x={band.label_x} y={band.label_y + 5} text-anchor={band.anchor}>
                {short(band_name(band))}
                <tspan class="value">{Money.format(band.amount, @report.currency)}</tspan>
              </text>
            </g>
          </.place>
          <rect
            class="middle"
            x={@middle.x}
            y={@middle.y}
            width="40"
            height={@middle.height}
            aria-hidden="true"
          />
        </svg>
      </div>
      <.picture_tip />
      <details id={"#{@id}-table"} phx-mounted={JS.ignore_attributes("open")}>
        <summary>{gettext("As a table")}</summary>
        <div class="table-scroll">
          <table class="flow">
            <thead>
              <tr>
                <th scope="col">{gettext("Way")}</th>
                <th scope="col">{gettext("Category")}</th>
                <th scope="col">{gettext("Amount")}</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={
                {band, way} <-
                  Enum.map(@came_all, &{&1, gettext("From")}) ++
                    Enum.map(@went_all, &{&1, gettext("To")})
              }>
                <td>{way}</td>
                <th scope="row"><.link navigate={band.path}>{band_name(band)}</.link></th>
                <td><.amount value={band.amount} currency={@report.currency} /></td>
              </tr>
            </tbody>
          </table>
        </div>
      </details>
    </figure>
    """
  end

  # How thick each band is, and how far down it begins, with room for its name
  defp lay_out(bands, scale) do
    {bands, height} =
      Enum.map_reduce(bands, 0, fn band, y ->
        thick = max(Decimal.to_float(band.amount) * scale, 7.0)
        room = max(thick, @flow_line)
        {Map.merge(band, %{thick: thick, y: y + (room - thick) / 2}), y + room + @flow_gap}
      end)

    {bands, max(height - @flow_gap, 0)}
  end

  defp draw_bands(bands, top, down, way) do
    {outer, inner, label, anchor, icon} =
      if way == :in,
        do: {@flow_left, @flow_middle, @flow_left - 44, "end", @flow_left - 36},
        else:
          {@width - @flow_left, @flow_middle + 40, @width - @flow_left + 44, "start",
           @width - @flow_left + 10}

    {bands, _} =
      Enum.map_reduce(bands, top, fn band, y ->
        from = band.y + down
        half = (outer + inner) / 2
        [a, b, c, d] = Enum.map([from, y, y + band.thick, from + band.thick], &round1/1)

        drawn = %{
          d:
            "M#{outer} #{a}C#{half} #{a} #{half} #{b} #{inner} #{b}V#{c}" <>
              "C#{half} #{c} #{half} #{d} #{outer} #{d}Z",
          label_x: if(band_icon(band), do: label, else: icon + if(way == :in, do: 26, else: 0)),
          label_y: round1(from + band.thick / 2),
          anchor: anchor,
          icon_x: icon
        }

        {Map.merge(band, drawn), y + band.thick}
      end)

    bands
  end

  defp band_name(%{category: %Category{} = category}), do: Category.name(category)
  defp band_name(%{category: nil}), do: gettext("No Category")

  defp band_name(%{category: :left}), do: gettext("Left over")
  defp band_name(%{category: :before}), do: gettext("From before")

  defp band_color(%{category: %Category{color: color}}), do: "var(--c#{color})"
  defp band_color(%{category: nil}), do: "var(--track)"
  defp band_color(_), do: "var(--panel)"

  defp band_icon(%{category: %Category{icon: icon}}), do: icon
  defp band_icon(_), do: nil

  # What there is room for. All of it is in the table.
  defp short(name),
    do: if(String.length(name) > 24, do: String.slice(name, 0, 23) <> "…", else: name)

  attr :path, :any, default: nil
  attr :tip, :string, required: true
  attr :label, :string, default: nil
  attr :tabindex, :string, default: nil
  slot :inner_block, required: true

  defp place(assigns) do
    ~H"""
    <.link
      :if={@path}
      navigate={@path}
      class="place"
      tabindex={@tabindex}
      data-picture-item
      data-tip={@tip}
      aria-label={@label}
    >
      {render_slot(@inner_block)}
    </.link>
    <g
      :if={!@path}
      class="place"
      role="button"
      tabindex={@tabindex || "0"}
      data-picture-item
      data-tip={@tip}
      aria-label={@label}
    >
      {render_slot(@inner_block)}
    </g>
    """
  end

  defp picture_tip(assigns) do
    ~H"""
    <div class="picture-tip" aria-live="polite" hidden>
      <span data-tip-text></span>
      <a class="picture-tip-link button" hidden>{gettext("Open")}</a>
    </div>
    """
  end

  defp month_tip(row, currency) do
    [
      month(row.name),
      "#{gettext("In")} #{Money.format(row.now.in.all, currency)}",
      "#{gettext("Out")} #{Money.format(row.now.out.all, currency)}",
      "#{gettext("Net")} #{Money.format(row.now.net, currency)}"
    ]
    |> Enum.join(" · ")
  end

  # Floats are only for where things are drawn.
  defp draw(points, path, compared) do
    {first, _} = hd(points)
    {last, _} = List.last(points)
    span = max(Date.diff(last, first), 1)
    x = fn date -> @left + (@width - @left - @right) * Date.diff(date, first) / span end

    ticks = (points ++ compared) |> Enum.map(&elem(&1, 1)) |> ticks()
    low = Decimal.to_float(hd(ticks))
    high = Decimal.to_float(List.last(ticks))

    y = fn amount ->
      @top + (@height - @top - @bottom) * (high - Decimal.to_float(amount)) / (high - low)
    end

    dates = [nil | Enum.map(points, &elem(&1, 0))]
    xs = for {date, _} <- points, do: x.(date)
    middles = Enum.zip_with(xs, tl(xs), &((&1 + &2) / 2))
    edges = Enum.zip([hd(xs) | middles], middles ++ [List.last(xs)])

    marks =
      for {{date, amount}, before, {from, to}} <- Enum.zip([points, dates, edges]) do
        %{
          date: date,
          amount: amount,
          x: round1(x.(date)),
          y: round1(y.(amount)),
          from: round1(from),
          width: round1(to - from),
          # Beside the line, where there is room
          tip:
            round1(
              if(x.(date) + 14 + @tip > @width - 4, do: x.(date) - 14 - @tip, else: x.(date) + 14)
            ),
          path: path && path.(before, date)
        }
      end

    y = &round1(y.(&1))
    {marks, Enum.map(ticks, &{&1, y.(&1)}), date_ticks(marks), y}
  end

  defp round1(number), do: Float.round(number / 1, 1)

  # Up to seven of the dates, about evenly apart
  defp date_ticks(marks) do
    count = min(length(marks) - 1, 6)
    [from, to] = [hd(marks).x, List.last(marks).x]

    ticks =
      for n <- 0..count do
        x = from + n * (to - from) / count
        mark = Enum.min_by(marks, &abs(&1.x - x))

        {mark.date, mark.x,
         if(n == 0, do: "start", else: if(n == count, do: "end", else: "middle"))}
      end

    Enum.uniq_by(ticks, &elem(&1, 0))
  end

  # Round amounts, evenly apart, around all of these
  defp ticks(amounts) do
    low = Enum.min(amounts, Decimal)
    high = Enum.max(amounts, Decimal)
    span = high |> Decimal.sub(low) |> Decimal.to_float()
    # Where nothing changes, the line runs through the middle.
    span = if span == 0.0, do: max(abs(Decimal.to_float(low)) / 5, 1.0), else: span
    power = :math.pow(10, Float.floor(:math.log10(span / 4)))
    factor = Enum.find([1, 2, 5, 10], &(&1 * power >= span / 4))
    step = Decimal.mult(factor, power |> Decimal.from_float() |> Decimal.normalize())

    from = low |> Decimal.div(step) |> Decimal.round(0, :floor) |> Decimal.to_integer()
    to = high |> Decimal.div(step) |> Decimal.round(0, :ceiling) |> Decimal.to_integer()

    {from, to} = if from == to, do: {from - 1, to + 1}, else: {from, to}
    for n <- from..to, do: Decimal.mult(n, step)
  end
end
