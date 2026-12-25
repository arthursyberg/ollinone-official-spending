defmodule SpendingWeb.RecurringCase do
  @moduledoc """
  For tests of Recurring Transactions: `use SpendingWeb.RecurringCase, async: true`.
  `ctx` needs a `conn` and the `account`'s path. `repeat/5` adds what repeats, and the
  others read `/recurring`.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.RecurringCase
      import SpendingWeb.SyncCase, only: [shown: 2]
    end
  end

  @doc "Adds one on each day, with the amounts in turn, and returns their paths."
  def repeat(ctx, description, amounts, days, direction \\ "debit") do
    for {day, amount} <- Enum.zip(days, Stream.cycle(amounts)) do
      add_transaction(ctx.conn, ctx.account,
        description: description,
        amount: amount,
        date: day,
        direction: direction
      )
    end
  end

  def bills(conn), do: read(conn, "#bills li")
  def paychecks(conn), do: read(conn, "#paychecks li")
  def bill(conn, name), do: conn |> bills() |> one(name)
  def paycheck(conn, name), do: conn |> paychecks() |> one(name)
  def names(conn), do: Enum.map(bills(conn), & &1.name)

  defp one(found, name) do
    case Enum.filter(found, &(&1.name == name)) do
      [one] -> one
      _ -> ExUnit.Assertions.flunk("not one #{name}: #{inspect(found)}")
    end
  end

  defp read(conn, selector) do
    for li <- conn |> page() |> LazyHTML.query(selector) do
      %{
        name: part(li, ".name"),
        amount: part(li, ".each"),
        yearly: part(li, ".yearly .amount"),
        next: li |> part(".next") |> String.replace("next on ", ""),
        every: part(li, ".every"),
        text: text(li),
        path: li |> LazyHTML.query("a") |> LazyHTML.attribute("href") |> hd()
      }
    end
  end

  def coming_up(conn),
    do: for(li <- conn |> page() |> LazyHTML.query("#coming-up li"), do: text(li))

  def expected(conn), do: conn |> page() |> part("#expected")

  @doc "What the calendar has, by day."
  def calendar(conn) do
    {:ok, view, _} = live(conn, "/recurring")
    calendar_of(view)
  end

  def calendar_of(view) do
    for day <- view |> render() |> LazyHTML.from_document() |> LazyHTML.query("[data-day]"),
        items = for(a <- LazyHTML.query(day, "a"), do: text(a)),
        items != [],
        into: %{},
        do: {day |> LazyHTML.attribute("data-day") |> hd(), items}
  end

  defp page(conn), do: conn |> get("/recurring") |> html_response(200) |> LazyHTML.from_document()
  defp part(html, selector), do: html |> LazyHTML.query(selector) |> text()

  def text(html) do
    html
    |> LazyHTML.to_html()
    |> String.replace("<", " <")
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
    |> String.replace(" ,", ",")
  end
end
