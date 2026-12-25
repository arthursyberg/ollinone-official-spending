defmodule SpendingWeb.OverviewCase do
  @moduledoc """
  For tests of the Overview: `use SpendingWeb.OverviewCase, async: true` starts Spending on
  June 15, 2026 with Ana signed in as `ctx.conn`, who has the Account `ctx.account`. The
  functions here read the page.
  """
  use ExUnit.CaseTemplate
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  import SpendingWeb.PendingCase, only: [open: 2, query: 2, text: 1]

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.OverviewCase
      import SpendingWeb.PendingCase, only: [open: 2, query: 2, text: 1]
      import SpendingWeb.RecurringCase, only: [repeat: 4, repeat: 5]
      setup :start
    end
  end

  def start(_) do
    app = start_spending()
    Spending.TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    conn = sign_in(app, "ana")
    %{app: app, conn: conn, account: add_account(conn, name: "Checking")}
  end

  def month_start(conn, day) do
    conn
    |> open("/settings")
    |> form("#settings", settings: %{month_start: day})
    |> render_submit()
  end

  @doc "What the middle of the circle says: its label, amount, note and the rest."
  def middle(view), do: for(line <- query(view, "#left > *"), do: text(line))

  @doc "The sum behind it, opened as a User does: amounts by part."
  def sum(view) do
    unless has_element?(view, "#left[aria-expanded=true]"),
      do: view |> element("#left") |> render_click()

    for row <- query(view, "#left-sum [data-part]"), into: %{} do
      [part] = LazyHTML.attribute(row, "data-part")
      {part, row |> LazyHTML.query(".amount") |> text()}
    end
  end

  @doc "A day in the table of days: `kind` is how its bar is drawn."
  def day(view, date) do
    [spent, bills] = for(cell <- query(view, "[data-day='#{date}'] td"), do: text(cell))
    [kind] = view |> query("[data-day='#{date}']") |> LazyHTML.attribute("class")
    %{spent: spent, bills: bills, kind: kind}
  end

  @doc "The bubbles, as they say what they are, the largest first."
  def bubbles(view), do: for(title <- query(view, "#bubbles title"), do: text(title))

  @doc "The ids of the sections shown, in their order on the page."
  def sections(view),
    do: view |> query(".overview-row section[id]") |> LazyHTML.attribute("id")

  @doc "What is behind the first of those links: its sum, and the names in the list."
  def behind(conn, view, selector) do
    [path | _] = view |> query(selector) |> LazyHTML.attribute("href")
    behind(conn, path)
  end

  @doc "What is behind the bubble of that Category."
  def behind_bubble(conn, view, name) do
    [path] =
      for a <- query(view, "#bubbles a"),
          a |> LazyHTML.query("title") |> text() |> String.starts_with?(name),
          do: a |> LazyHTML.attribute("href") |> hd()

    behind(conn, path)
  end

  defp behind(conn, path) do
    list = open(conn, path)
    names = for(b <- query(list, "#transactions a > span:first-child > b"), do: text(b))
    {text(query(list, "#sum .amount")), Enum.sort(names)}
  end
end
