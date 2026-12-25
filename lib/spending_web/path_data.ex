defmodule SpendingWeb.PathData do
  @moduledoc """
  The `d` of an SVG path as the lines and curves that PDF has. It knows what the icons
  are drawn with: every command but `Q` and `T`, and only arcs of circles.
  """

  @type command :: {String.t(), [number]}

  @doc "As `m`, `l`, `c` and `h` with absolute points, each as PDF writes them."
  @spec curves(String.t()) :: [command]
  def curves(d) do
    ~r/([a-zA-Z])([^a-zA-Z]*)/
    |> Regex.scan(d, capture: :all_but_first)
    |> Enum.flat_map(fn [command, numbers] ->
      numbers =
        for [n] <- Regex.scan(~r/-?(?:\d+\.?\d*|\.\d+)/, numbers), do: n |> number()

      repeat(command, numbers)
    end)
    |> Enum.flat_map_reduce({{0, 0}, {0, 0}, nil}, &step/2)
    |> elem(0)
  end

  defp number(text) do
    text = text |> String.replace(~r/^(-?)\./, "\\g{1}0.")
    text |> Float.parse() |> elem(0)
  end

  # What follows a move without a command is lines.
  defp repeat(command, numbers) do
    case {command, numbers} do
      {c, []} -> [{c, []}]
      {c, _} when c in ~w(m M) -> [{c, Enum.take(numbers, 2)} | more(c, Enum.drop(numbers, 2))]
      {c, _} -> for some <- Enum.chunk_every(numbers, count(c)), do: {c, some}
    end
  end

  defp more(_, []), do: []
  defp more("m", numbers), do: repeat("l", numbers)
  defp more("M", numbers), do: repeat("L", numbers)

  defp count(command) do
    case String.downcase(command) do
      "l" -> 2
      "h" -> 1
      "v" -> 1
      "c" -> 6
      "s" -> 4
      "a" -> 7
    end
  end

  # With where the pen is, where what it draws began, and what a curve before bent toward
  defp step({command, numbers}, {{x, y} = at, start, bent}) do
    relative = command == String.downcase(command)
    {dx, dy} = if relative, do: at, else: {0, 0}

    case {String.downcase(command), numbers} do
      {"m", [a, b]} -> {[{"m", [a + dx, b + dy]}], {{a + dx, b + dy}, {a + dx, b + dy}, nil}}
      {"l", [a, b]} -> line({a + dx, b + dy}, start)
      {"h", [a]} -> line({a + dx, y}, start)
      {"v", [b]} -> line({x, b + dy}, start)
      {"z", []} -> {[{"h", []}], {start, start, nil}}
      {"c", [a, b, c, d, e, f]} -> curve([a + dx, b + dy, c + dx, d + dy, e + dx, f + dy], start)
      {"s", [c, d, e, f]} -> smooth(at, bent || at, [c + dx, d + dy, e + dx, f + dy], start)
      {"a", [r, r, _, large, sweep, a, b]} -> arc(at, {a + dx, b + dy}, r, large, sweep, start)
    end
  end

  defp line({x, y}, start), do: {[{"l", [x, y]}], {{x, y}, start, nil}}

  defp curve([_, _, c, d, x, y] = points, start),
    do: {[{"c", points}], {{x, y}, start, {c, d}}}

  # It goes on the way the one before came.
  defp smooth({x, y}, {c, d}, points, start), do: curve([2 * x - c, 2 * y - d | points], start)

  defp arc({x1, y1}, {x2, y2} = to, r, large, sweep, start) do
    {half_x, half_y} = {(x2 - x1) / 2, (y2 - y1) / 2}
    half = :math.sqrt(half_x * half_x + half_y * half_y)
    # One that is too small to reach is made just large enough.
    r = max(r, half)
    away = :math.sqrt(max(r * r - half * half, 0.0)) / half
    side = if large == sweep, do: -1, else: 1
    {cx, cy} = {x1 + half_x - side * away * half_y, y1 + half_y + side * away * half_x}

    from = :math.atan2(y1 - cy, x1 - cx)
    turn = :math.atan2(y2 - cy, x2 - cx) - from

    turn =
      cond do
        sweep == 1 and turn < 0 -> turn + 2 * :math.pi()
        sweep == 0 and turn > 0 -> turn - 2 * :math.pi()
        true -> turn
      end

    # A curve comes close enough to a quarter of a circle.
    count = max(ceil(abs(turn) / (:math.pi() / 2) - 1.0e-6), 1)
    step = turn / count
    handle = 4 / 3 * :math.tan(step / 4) * r

    curves =
      for n <- 0..(count - 1) do
        {a, b} = {from + n * step, from + (n + 1) * step}
        {ax, ay} = {cx + r * :math.cos(a), cy + r * :math.sin(a)}
        {bx, by} = {cx + r * :math.cos(b), cy + r * :math.sin(b)}

        {"c",
         [
           ax - handle * :math.sin(a),
           ay + handle * :math.cos(a),
           bx + handle * :math.sin(b),
           by - handle * :math.cos(b),
           bx,
           by
         ]}
      end

    {curves, {to, start, nil}}
  end
end
