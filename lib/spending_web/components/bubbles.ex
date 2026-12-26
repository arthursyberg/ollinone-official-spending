defmodule SpendingWeb.Bubbles do
  @moduledoc """
  What a month's money went to, as a bubble for each Category, whose area is the amount.
  Those too small to hold their name join "Other", or have it below them if that would
  leave nothing but "Other". Each is a link that says what it is,
  which is also the text form.
  """
  use SpendingWeb, :html
  alias Spending.{Category, Money}
  alias SpendingWeb.Selection

  @width 690
  @height 350
  # Around the drawing, for the shadow, and between bubbles
  @edge 8
  @gap 9
  @largest 136
  # The smallest that holds an icon, a name and an amount
  @smallest 47
  # The smallest with its text below it, where there are many and all are small
  @tiny 20
  @bubbles 9

  @doc "`spent` is `{category, amount}`, the largest first, with nil for no Category."
  attr :spent, :list, required: true
  attr :selection, :map, required: true, doc: "what the amounts are of"

  def bubbles(assigns) do
    total = assigns.spent |> Enum.map(&elem(&1, 1)) |> Enum.reduce(&Decimal.add/2)

    assigns =
      assign(assigns,
        width: @width,
        height: @height,
        bubbles:
          for {item, {x, y, r}} <- arrange(assigns.spent, total) do
            draw(item, x, y, r, assigns.selection)
          end
      )

    ~H"""
    <div class="bubbles-box" data-picture>
      <svg
        class="bubbles"
        id="bubbles"
        role="group"
        viewBox={"0 0 #{@width} #{@height}"}
        aria-label={gettext("What each Category took. The area of a circle is the amount.")}
      >
        <.link
          :for={b <- @bubbles}
          navigate={b.path}
          class={b.small && "small"}
          data-picture-item
          data-tip={b.label}
        >
          <title>{b.label}</title>
          <g aria-hidden="true">
            <circle class="shade" cx={b.x + 5} cy={b.y + 5} r={b.r} />
            <circle class="bubble" cx={b.x} cy={b.y} r={b.r} style={"fill: var(--#{b.color})"} />
            <g
              :if={!b.small}
              class={["sign", b.color == "track" && "plain"]}
              transform={"translate(#{r1(b.x - b.icon_size / 2)} #{r1(b.y - b.r * 0.57)}) scale(#{Float.round(b.icon_size / 24, 3)})"}
            >
              <SpendingWeb.CategoryIcons.paths name={b.icon} />
            </g>
            <text
              class={["name", b.color == "track" && "plain"]}
              x={b.x}
              y={b.name_y}
              font-size={b.name_size}
            >
              {b.short}
            </text>
            <text
              class={["value", b.color == "track" && "plain"]}
              x={b.x}
              y={b.value_y}
              font-size={b.value_size}
            >
              {b.amount}
            </text>
          </g>
        </.link>
      </svg>
      <div class="picture-tip" aria-live="polite" hidden>
        <span data-tip-text></span>
        <a class="picture-tip-link button" hidden>{gettext("Open")}</a>
      </div>
    </div>
    """
  end

  defp draw({categories, amount}, x, y, r, selection) do
    {name, icon, color} = look(categories)
    currency = selection.currency
    text = Money.brief(amount, currency)
    # Sizes as in docs/look/overview.html
    {icon_size, name_size, value_size} =
      cond do
        r > 100 -> {40, 17, 30}
        r > 68 -> {26, 14, 20}
        r > 60 -> {26, 14, 16}
        true -> {20, 13, 16}
      end

    small = r < @smallest
    room = if small, do: 2 * @smallest, else: 2 * r
    value_size = min(value_size, r1(room * 0.86 / (0.8 * String.length(text))))
    name_y = if small, do: y + r + 18, else: y + r * 0.07 + 5

    %{
      x: r1(x),
      y: r1(y),
      r: r1(r),
      small: small,
      short: shorten(name, trunc(room * 0.88 / (name_size * 0.55))),
      icon: icon,
      color: color,
      icon_size: icon_size,
      name_size: name_size,
      value_size: value_size,
      name_y: r1(name_y),
      value_y: r1(name_y + if(small, do: 18, else: value_size + 4)),
      amount: text,
      label: label(name, text, amount, currency),
      path: behind(categories, selection)
    }
  end

  # As it is drawn, for who says it aloud to open it, and exactly if that is something else
  defp label(name, text, amount, currency) do
    exact = Money.format(amount, currency)

    if exact == text or Decimal.integer?(amount),
      do: "#{name} #{text}",
      else: "#{name} #{text} (#{exact})"
  end

  # What came in without a Category pays back nothing, so it isn't taken off what went out.
  defp behind([nil], selection),
    do: Selection.path(Map.merge(selection, %{categories: [nil], way: :out}))

  defp behind(categories, %{period: period} = selection) do
    if nil in categories do
      days = %{period: "days", from: to_string(period.first), to: to_string(period.last)}
      ~p"/reports?#{days}"
    else
      Selection.path(Map.put(selection, :categories, Enum.map(categories, & &1.id)))
    end
  end

  defp look([nil]), do: {gettext("No Category"), "dots", "track"}
  defp look([category]), do: {Category.name(category), category.icon, "c#{category.color}"}
  defp look(_), do: {gettext("Other"), "dots", "c7"}

  defp shorten(name, most) do
    if String.length(name) <= most,
      do: name,
      else: String.trim_trailing(String.slice(name, 0, max(most - 1, 1))) <> "…"
  end

  defp r1(number), do: Float.round(number * 1.0, 1)

  # Only for drawing from here on. As many as can hold their text; the rest are one.
  defp arrange(spent, total) do
    all = for {category, amount} <- spent, do: {[category], amount}

    share = fn {_, amount} ->
      amount |> Decimal.div(total) |> Decimal.to_float() |> :math.sqrt()
    end

    layout = fn least, fewest ->
      Enum.find_value(min(length(all), @bubbles)..fewest//-1, &lay_out(all, &1, share, least))
    end

    layout.(@smallest, 2) || layout.(@tiny, 2) || layout.(@tiny, 1)
  end

  defp lay_out(all, n, share, least) do
    {items, rest} = split(all, n)

    items =
      if rest == [],
        do: items,
        else: items ++ [{Enum.flat_map(rest, &elem(&1, 0)), sum(rest)}]

    placed = fit(Enum.map(items, share))

    # The last one may be small, with its name below it.
    if Enum.all?(Enum.drop(placed, -1), fn {_, _, r} -> r >= least end),
      do: Enum.zip(items, placed)
  end

  # The Category that is called Other goes with the rest, as there can't be two.
  defp split(all, n) when length(all) <= n, do: {all, []}

  defp split(all, n) do
    {items, rest} = Enum.split(all, n - 1)
    {others, items} = Enum.split_with(items, &match?({[%{key: "other"}], _}, &1))
    {items, others ++ rest}
  end

  defp sum(items), do: items |> Enum.map(&elem(&1, 1)) |> Enum.reduce(&Decimal.add/2)

  # The largest that they all have room for
  defp fit(shares) do
    most = Enum.max(shares)

    (@largest / most)
    |> Stream.iterate(&(&1 * 0.97))
    |> Enum.find_value(fn scale ->
      radii = Enum.map(shares, &max(&1 * scale, 3.0))
      # A small one has its text below it.
      slots = Enum.map(radii, &if(&1 < @smallest, do: max(&1 + 32, 52.0), else: &1))

      with [_ | _] = placed <- place(slots) do
        for {{x, y, slot}, r} <- Enum.zip(spread(placed), radii),
            do: {x, if(r < @smallest, do: y - slot + r + 4, else: y), r}
      end
    end)
  end

  # Further apart from side to side, as far as there is room, and in the middle of it
  defp spread([{first, _, _} | _] = placed) do
    wider =
      for {x, _, r} <- placed, x != first, reduce: 1.3 do
        most ->
          room = if x > first, do: @width - @edge - r - first, else: first - @edge - r
          min(most, room / abs(x - first))
      end

    placed = for {x, y, r} <- placed, do: {first + (x - first) * max(wider, 1.0), y, r}
    left = placed |> Enum.map(fn {x, _, r} -> x - r end) |> Enum.min()
    right = placed |> Enum.map(fn {x, _, r} -> x + r end) |> Enum.max()
    for {x, y, r} <- placed, do: {x + (@width - left - right) / 2, y, r}
  end

  # Each as far to the left as it can go, touching two others or an edge
  defp place(slots) do
    Enum.reduce_while(slots, [], fn r, placed ->
      spots =
        if placed == [],
          do: [{@edge + r, @height / 2}],
          else: Enum.filter(spots(placed, r), &free?(&1, r, placed))

      case spots do
        [] ->
          {:halt, nil}

        spots ->
          {x, y} =
            Enum.min_by(spots, fn {x, y} -> {Float.round(x + r, 2), abs(y - @height / 2)} end)

          {:cont, [{x, y, r} | placed]}
      end
    end)
    |> then(&(&1 && Enum.reverse(&1)))
  end

  defp spots(placed, r) do
    edges =
      for {x, y, other} <- placed, line <- [@edge + r, @height - @edge - r] do
        far = other + r + @gap
        apart = far * far - (line - y) * (line - y)

        if apart >= 0,
          do: [{x + :math.sqrt(apart), line}, {x - :math.sqrt(apart), line}],
          else: []
      end

    beside = for {x, y, other} <- placed, do: {x + other + r + @gap, y}

    pairs =
      for {a, n} <- Enum.with_index(placed), b <- Enum.drop(placed, n + 1), do: touching(a, b, r)

    List.flatten([edges, beside, pairs])
  end

  # Where one with that radius touches both
  defp touching({ax, ay, ar}, {bx, by, br}, r) do
    {a, b} = {ar + r + @gap, br + r + @gap}
    {dx, dy} = {bx - ax, by - ay}
    apart = :math.sqrt(dx * dx + dy * dy)
    along = (a * a - b * b + apart * apart) / (2 * apart)
    aside = a * a - along * along

    if aside < 0 do
      []
    else
      h = :math.sqrt(aside)
      {mx, my} = {ax + along * dx / apart, ay + along * dy / apart}

      for sign <- [1, -1],
          do: {mx + sign * h * dy / apart, my - sign * h * dx / apart}
    end
  end

  defp free?({x, y}, r, placed) do
    slack = 0.01

    x - r >= @edge - slack and x + r <= @width - @edge + slack and
      y - r >= @edge - slack and y + r <= @height - @edge + slack and
      Enum.all?(placed, fn {ox, oy, other} ->
        far = other + r + @gap - slack
        (x - ox) * (x - ox) + (y - oy) * (y - oy) >= far * far
      end)
  end
end
