defmodule SpendingWeb.ReportPDF do
  @moduledoc """
  A report as PDF, drawn here with Mudbrick: it needs no browser, no other program and no
  file but the fonts in `priv/fonts`, which are cut from the ones pages use (see the
  README there). A Category has its color and icon, as everywhere.

  Texts are written as numbers of glyphs, so nothing a bank says can become a command in
  the file. The fonts have the letters of Latin alphabets only. A name in others shows as
  empty boxes, which `boxes?/1` knows, for pages to say. Dates and amounts are then
  written as in English.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import SpendingWeb.Components, only: [month: 1]
  alias Mudbrick.ContentStream
  alias Spending.{Account, Accounts, Category, Locale, Money, Report, TimeZone}
  alias SpendingWeb.{CategoryIcons, Components, Net, PathData}

  # US Letter, in points
  @width 612
  @height 792
  @margin 44
  @right @width - @margin
  @bars 214
  @bars_width 210

  @regular File.read!("priv/fonts/archivo-regular.ttf")
  @bold File.read!("priv/fonts/archivo-bold.ttf")
  @external_resource "priv/fonts/archivo-regular.ttf"
  @external_resource "priv/fonts/archivo-bold.ttf"
  @external_resource "assets/css/app.css"

  # The letters that both have
  @letters [@regular, @bold]
           |> Enum.map(fn font ->
             font |> Mudbrick.OpenType.parse() |> Map.fetch!(:cmap) |> Map.keys() |> MapSet.new()
           end)
           |> Enum.reduce(&MapSet.intersection/2)

  # The colors of docs/look.md, in light mode, from where they are written down
  @colors ~r/--([a-z0-9]+): (?:light-dark\()?#(..)(..)(..)/
          |> Regex.scan(File.read!("assets/css/app.css"), capture: :all_but_first)
          |> Map.new(fn [name | rgb] ->
            {name, rgb |> Enum.map(&(String.to_integer(&1, 16) / 255)) |> List.to_tuple()}
          end)

  # One that can't be drawn stops the build.
  @icons Map.new(Category.icons(), &{&1, PathData.curves(CategoryIcons.path(&1))})

  defmodule Drawing do
    @moduledoc "What Mudbrick has no function for: shapes that are filled, and curves. Only numbers of ours are in it."
    defstruct [:data]

    defimpl Mudbrick.Object do
      def to_iodata(drawing), do: drawing.data
    end
  end

  @doc "The file. `address` is a `SpendingWeb.ReportAddress`, and `reports` are from `Spending.Report`."
  @spec render(Spending.User.t(), map, [Report.t()]) :: iodata
  def render(user, address, reports) do
    locale = Locale.current()
    if not writes?(reports), do: Locale.put("en")
    file = draw_all(user, address, reports)
    Locale.put(locale)
    file
  end

  @doc "Whether the file shows a name in those reports without some of its letters."
  @spec boxes?([Report.t()]) :: boolean
  def boxes?(reports) do
    names =
      for report <- reports, row <- report.merchants ++ report.categories do
        case row do
          %{name: "" <> name} -> name
          %{category: %Category{} = category} -> Category.name(category)
          _ -> ""
        end
      end

    not Enum.all?(names, &shows?/1)
  end

  # Whether the User's own dates and amounts can be shown
  defp writes?(reports) do
    days = for month <- 1..12, do: Date.new!(2026, month, 28)
    dates = Enum.flat_map(days, &[Locale.day(&1), Locale.short_day(&1), Locale.month(&1)])
    amounts = for r <- reports, do: Money.format(Decimal.new("-1234567890.12"), r.currency)
    Enum.all?(dates ++ amounts, &shows?/1)
  end

  defp shows?(text), do: text |> clean() |> to_charlist() |> Enum.all?(&(&1 in @letters))

  defp draw_all(user, address, reports) do
    about = about(user, address)
    title = gettext("Report")

    [compress: true, subset_fonts: true, fonts: %{regular: @regular, bold: @bold}]
    |> Keyword.merge(title: title, producer: "Spending", creator_tool: "Spending")
    |> Mudbrick.new()
    |> new_page()
    |> text(@margin, title, size: 26, font: :bold)
    |> down(24)
    |> lines(about)
    |> then(fn page ->
      if reports == [],
        do: page |> down(12) |> lines([gettext("There are no Transactions in it.")]),
        else: Enum.reduce(reports, page, &report(&2, &1))
    end)
    |> then(&Mudbrick.render(&1.on))
  end

  # What the report is of, as nobody sees the form it was asked for with
  defp about(user, %{selection: selection, before: before}) do
    accounts =
      if ids = selection[:accounts],
        do: for(a <- Accounts.list(user), ids == :seen or a.id in ids, do: Account.label(a))

    categories =
      if ids = selection[:categories] do
        parents = Spending.Categories.parents()
        all = Map.new(Spending.Repo.all(Category), &{&1.id, &1})

        for id <- ids,
            do:
              if(id,
                do: Category.full_name(%{all[id] | parent: parents[id]}),
                else: gettext("No Category")
              )
      end

    [
      Net.period(selection),
      before && gettext("Compared with %{period}", period: Net.period(before))
    ] ++
      for {name, values} <- [
            {gettext("Accounts"), accounts},
            {gettext("Categories"), categories},
            {gettext("Merchants"), selection[:merchants]},
            {gettext("Tags"), selection[:tags]},
            {gettext("Made on"), [Components.day(TimeZone.today(user))]}
          ],
          values,
          do: "#{name}: #{Enum.join(values, ", ")}"
  end

  defp lines(page, lines) do
    for line <- lines, line, reduce: page do
      page -> page |> text(@margin, line, size: 10, width: @right - @margin) |> down(15)
    end
  end

  # The parts of a report

  defp report(page, report) do
    page
    |> room(170)
    |> down(22)
    |> heading(gettext("Net in %{currency}", currency: Money.name(report.currency)), 16)
    |> down(28)
    |> amount(@margin, report.total.now.net, report, size: 24, align: :left)
    |> down(20)
    |> way(
      report,
      gettext("In"),
      report.total.now.in,
      report.total.before && report.total.before.in
    )
    |> way(
      report,
      gettext("Out"),
      report.total.now.out,
      report.total.before && report.total.before.out
    )
    |> before_net(report)
    |> months(report)
    |> rows(report, report.categories, gettext("Spent by Category"), :out)
    |> rows(report, report.categories, gettext("Money in by Category"), :in)
    |> rows(report, report.merchants, gettext("Spent by merchant"), :out)
    |> rows(report, report.merchants, gettext("Money in by merchant"), :in)
  end

  defp way(page, report, name, now, before) do
    money = &Money.format(&1, report.currency)

    said =
      gettext("%{name}: %{amount}, of which %{moved} moved between Accounts",
        name: name,
        amount: money.(now.all),
        moved: money.(now.moved)
      )

    said =
      if before,
        do: gettext("%{now}. Before: %{amount}", now: said, amount: money.(before.all)),
        else: said

    lines(page, [said])
  end

  defp before_net(page, %{total: %{before: nil}}), do: page

  defp before_net(page, report) do
    lines(page, [
      gettext("Net before: %{amount}",
        amount: Money.format(report.total.before.net, report.currency)
      )
    ])
  end

  defp months(page, report) do
    most = most(for m <- report.months, part <- [m.now.in.all, m.now.out.all], do: part)

    page =
      page
      |> room(90)
      |> down(14)
      |> heading(gettext("By month"), 13)
      |> text(330, gettext("In"), size: 9, align: :right)
      |> text(450, gettext("Out"), size: 9, align: :right)
      |> text(@right, gettext("Net"), size: 9, align: :right)
      |> down(24)

    for month <- report.months, reduce: page do
      page ->
        page
        |> room(24)
        |> text(@margin, month(month.name), size: 10)
        |> bar(122, 3, 130, month.now.in.all, most, "in")
        |> bar(122, -5, 130, month.now.out.all, most, "over")
        |> amount(330, month.now.in.all, report)
        |> amount(450, month.now.out.all, report)
        |> amount(@right, month.now.net, report)
        |> down(24)
    end
  end

  defp rows(page, report, rows, title, way) do
    case Enum.filter(rows, &(Report.way(&1) == way)) do
      [] ->
        page

      rows ->
        most = most(for row <- rows, t <- [row.now, row.before], t, do: taken(t, way))
        page = page |> room(70) |> down(14) |> heading(title, 13) |> down(20)
        # The most that came in is last of them all.
        rows = if way == :in, do: Enum.reverse(rows), else: rows
        Enum.reduce(rows, page, &row(&2, report, &1, way, most)) |> down(4)
    end
  end

  defp row(page, report, row, way, most) do
    page =
      page
      |> room(if(row.before, do: 34, else: 24))
      |> label(row)
      |> bar(@bars, 1, @bars_width, taken(row.now, way), most, color(row))
      |> amount(@right, row.now.net, report)

    if row.before do
      page
      |> down(13)
      |> bar(@bars, 1, @bars_width, taken(row.before, way), most, "track")
      |> text(
        @right,
        gettext("before: %{amount}", amount: Money.format(row.before.net, report.currency)),
        size: 9,
        align: :right
      )
      |> down(21)
    else
      down(page, 24)
    end
  end

  defp color(%{name: "" <> _}), do: "ok"
  defp color(%{category: nil}), do: "track"
  defp color(%{category: category}), do: "c#{category.color}"

  defp label(page, %{name: "" <> name}), do: text(page, @margin, name, size: 10, width: 160)

  defp label(page, %{category: category} = row) do
    name = if category, do: Category.name(category), else: gettext("No Category")
    name = fit(page, name, :bold, 9, 130)
    left = if category, do: 20, else: 7
    width = left + width(page, name, :bold, 9) + 7

    page = box(page, @margin, -5, width, 17, color(row))
    page = if category, do: icon(page, @margin + 5, category.icon), else: page
    text(page, @margin + left, name, size: 9, font: :bold)
  end

  # Drawing. A page is Mudbrick's, `on`, with how high the next line is on it.

  defp new_page(%{on: on, number: number}), do: new_page(on, number + 1)
  defp new_page(document), do: new_page(document, 1)

  defp new_page(on, number) do
    %{on: Mudbrick.page(on, size: {@width, @height}), y: 24, number: number}
    |> text(@right, to_string(number), size: 9, align: :right)
    |> Map.put(:y, @height - 60)
  end

  defp room(page, height),
    do: if(page.y - height < @margin, do: new_page(page), else: page)

  defp down(page, points), do: %{page | y: page.y - points}

  defp heading(page, title, size),
    do: text(page, @margin, title, size: size, font: :bold, width: 280)

  defp amount(page, x, amount, report, opts \\ []) do
    opts = Keyword.merge([size: 10, font: :bold, align: :right], opts)
    text(page, x, Money.format(amount, report.currency), opts)
  end

  defp text(page, x, text, opts) do
    {width, opts} = Keyword.pop(opts, :width)
    font = opts[:font] || :regular
    text = if width, do: fit(page, text, font, opts[:size], width), else: clean(text)

    opts = [
      font: font,
      font_size: opts[:size],
      align: opts[:align] || :left,
      position: {x, page.y}
    ]

    if text == "", do: page, else: %{page | on: Mudbrick.text(page.on, text, opts)}
  end

  # On one line, without marks that say which way to read, and with the only narrow space
  # there is
  defp clean(text) do
    text
    |> String.replace(~r/[\p{Cc}\x{2028}\x{2029}]+/u, " ")
    |> String.replace(~r/\p{Cf}+/u, "")
    |> String.replace("\u202F", "\u00A0")
  end

  defp fit(page, text, font, size, width) do
    text = clean(text)

    if width(page, text, font, size) <= width do
      text
    else
      text
      |> String.graphemes()
      |> Enum.reduce_while({"", ""}, fn letter, {_, had} ->
        longer = had <> letter

        if width(page, longer <> "…", font, size) <= width,
          do: {:cont, {longer, longer}},
          else: {:halt, {had, had}}
      end)
      |> then(fn {had, _} -> String.trim_trailing(had) <> "…" end)
    end
  end

  defp width(%{on: {document, _}}, text, font, size) do
    fonts = Mudbrick.Document.root_page_tree(document).value.fonts
    Mudbrick.Font.width(fonts[font].value, size, text, auto_kern: true)
  end

  # Only for drawing
  defp most(amounts), do: amounts |> Enum.map(&Decimal.to_float/1) |> Enum.max(fn -> 0.0 end)

  defp taken(totals, way) do
    amount = if way == :out, do: Decimal.negate(totals.net), else: totals.net
    Decimal.max(amount, 0)
  end

  defp bar(page, x, above, most_width, amount, most, color) do
    share = if most > 0, do: Decimal.to_float(amount) / most, else: 0
    if share > 0, do: box(page, x, above, max(share * most_width, 2), 8, color), else: page
  end

  defp box(page, x, above, width, height, color) do
    draw(page, [
      paint(@colors[color], "rg"),
      paint(@colors["ink"], "RG"),
      numbers([1], "w"),
      numbers([x, page.y + above, width, height], "re"),
      "B"
    ])
  end

  # The square of 24 of an icon as one of 11
  defp icon(page, x, name) do
    draw(page, [
      paint(@colors["cink"], "RG"),
      numbers([11 / 24, 0, 0, -11 / 24, x, page.y + 9], "cm"),
      numbers([if(name == "dots", do: 3.5, else: 1.8)], "w"),
      "1 J 1 j",
      for({command, points} <- @icons[name], do: numbers(points, command)),
      "S"
    ])
  end

  defp draw(page, commands) do
    data = ["q\n", Enum.intersperse(commands, "\n"), "\nQ"]
    %{page | on: ContentStream.add(page.on, %Drawing{data: data})}
  end

  defp paint(rgb, command), do: rgb |> Tuple.to_list() |> numbers(command)

  defp numbers(numbers, command) do
    [
      Enum.map(numbers, &[:erlang.float_to_binary(&1 / 1, [:compact, decimals: 3]), " "]),
      command,
      "\n"
    ]
  end
end
