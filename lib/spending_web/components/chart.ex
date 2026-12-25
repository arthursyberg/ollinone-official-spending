defmodule SpendingWeb.Chart do
  @moduledoc """
  Charts, drawn here as SVG in the look of `docs/look.md`. A script is never needed:
  what a chart says of the place under the mouse is in it from the start. Its text
  form is a table that anyone can open, so the drawing itself is hidden from screen
  readers.
  """
  use SpendingWeb, :html
  alias Spending.Money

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
    <figure id={@id} class={["chart", @estimate && "estimate"]} aria-label={@title}>
      <svg viewBox={"0 0 #{@width} #{@height}"} aria-hidden="true">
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
        <.place :for={mark <- @marks} path={mark.path}>
          <rect class="target" x={mark.from} y={@top} width={mark.width} height={@bottom - @top} />
          <g class="tip">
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
      <details>
        <summary>{gettext("As a table")}</summary>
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
      </details>
    </figure>
    """
  end

  attr :path, :string, required: true
  slot :inner_block, required: true

  # The keyboard finds the same links in the table.
  defp place(assigns) do
    ~H"""
    <.link :if={@path} navigate={@path} class="place" tabindex="-1">{render_slot(@inner_block)}</.link>
    <g :if={!@path} class="place">{render_slot(@inner_block)}</g>
    """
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
