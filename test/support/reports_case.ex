defmodule SpendingWeb.ReportsCase do
  @moduledoc """
  For tests of reports: `use SpendingWeb.ReportsCase, async: true`. It is June 15, 2026.
  Ana (`ctx.conn`) has two months of money in Checking and on her Card, some of it moved
  between them.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest, only: [get: 2]
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  alias Spending.TestClock

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.ReportsCase
      setup :two_months
    end
  end

  def two_months(_ctx) do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    conn = sign_in(app, "ana")
    checking = add_account(conn, name: "Checking")
    card = add_account(conn, name: "Card")
    pay = [category: "Income › Paycheck", direction: "credit"]

    for {account, name, amount, date, fields} <- [
          {checking, "Acme", "2000", "2026-05-01", pay},
          {checking, "Acme", "2000", "2026-06-01", pay},
          {card, "Blue Cup", "4", "2026-05-03", category: "Eating out › Coffee"},
          {card, "BLUE CUP", "6", "2026-06-03", category: "Eating out › Coffee"},
          {card, "Trattoria", "50", "2026-06-04", category: "Eating out"},
          {checking, "Corner Market", "80.25", "2026-05-09", category: "Groceries"},
          {checking, "Corner Market", "60.25", "2026-06-09", category: "Groceries"},
          {checking, "Zzyzx", "9", "2026-06-10", []},
          {checking, "Card bill", "300", "2026-06-11", []},
          {card, "Payment", "300", "2026-06-11", direction: "credit"}
        ],
        do: add(conn, account, name, amount, date, fields)

    %{app: app, conn: conn, checking: checking, card: card}
  end

  def add(conn, account, name, amount, date, fields \\ []) do
    fields = [description: name, amount: amount, date: date] ++ fields
    add_transaction(conn, account, fields)
  end

  @doc "The page of the report with those fields in its address."
  def report(conn, fields \\ %{}) do
    {:ok, view, _} = live(conn, address("/reports", fields))
    view
  end

  def address(path, fields) when fields == %{}, do: path
  def address(path, fields), do: path <> "?" <> URI.encode_query(fields)

  def all(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  def text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  def texts(view, selector), do: for(e <- all(view, selector), do: text(e))

  @doc "Name and amount of each bar, with what was before if there is a comparison."
  def bars(view, panel, way) do
    for row <- all(view, ".#{panel} [data-way=#{way}] .bars li") do
      [name | _] = for e <- LazyHTML.query(row, ".what"), do: text(e)
      List.to_tuple([name | for(e <- LazyHTML.query(row, ".amount"), do: text(e))])
    end
  end

  @doc "Each row of a table, with a space between its cells."
  def rows(view, table) do
    for row <- all(view, table <> " tbody tr"),
        do: Enum.map_join(LazyHTML.query(row, "th, td"), " ", &text/1)
  end
end
