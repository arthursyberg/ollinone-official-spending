defmodule SpendingWeb.BudgetCase do
  @moduledoc """
  For tests of Budgets: `use SpendingWeb.BudgetCase, async: true` starts Spending with Ana
  signed in as `ctx.conn`, on June 15, 2026. `add_budget/3` adds one as a User does, and
  `limits/2` and `budget/2` read `/budgets`. With another case, import it.
  """
  use ExUnit.CaseTemplate
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  import SpendingWeb.PendingCase, only: [open: 2, query: 2, text: 1]

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.{BudgetCase, SyncCase}
      import SpendingWeb.PendingCase, only: [open: 2, query: 2, text: 1, rows: 2]
      setup :start
    end
  end

  def start(_) do
    app = start_spending()
    Spending.TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{app: app, conn: sign_in(app, "ana")}
  end

  @doc """
  Adds a Budget over the Accounts at those paths and returns its page's path. `limits` are
  amounts by Category, as in `%{"Eating out › Coffee" => "20"}`; `fields` as the form has them.
  """
  def add_budget(conn, accounts, limits, fields \\ []) do
    view = open(conn, "/budgets/new")
    fill_budget(view, accounts, limits, [name: "Home"] ++ fields) |> sent()
    name = fields[:name] || "Home"
    conn |> budget(name) |> LazyHTML.query("a.change") |> LazyHTML.attribute("href") |> hd()
  end

  @doc "Changes the Budget at that path: all its Accounts and limits."
  def change_budget(conn, path, accounts, limits, fields \\ []),
    do: conn |> open(path) |> fill_budget(accounts, limits, fields) |> sent()

  defp sent(result), do: {:error, {:live_redirect, %{to: "/budgets"}}} = result

  @doc "Sends the form as it is with these in it, and returns what comes back."
  def fill_budget(view, accounts, limits, fields \\ []) do
    # The first is the hidden field, which a browser always sends.
    ids = ["" | for("/accounts/" <> id <- accounts, do: id)]
    all = query(view, "input[name^='budget[amounts]']")

    amounts =
      for input <- all, into: %{} do
        "amount-" <> id = input |> LazyHTML.attribute("id") |> hd()
        {id, limits[input |> LazyHTML.attribute("aria-label") |> hd()] || ""}
      end

    view
    |> form("#budget", budget: Map.merge(Map.new(fields), %{account_ids: ids, amounts: amounts}))
    |> render_submit()
  end

  def share_budget(conn, path, username) do
    conn
    |> open(path <> "/share")
    |> form("#share", share: %{username: username})
    |> render_submit()
  end

  @doc "The panel of the Budget with that name."
  def budget(conn, name \\ "Home") do
    conn
    |> open("/budgets")
    |> query(".budget")
    |> Enum.find(&(text(LazyHTML.query(&1, "h2")) == name))
  end

  @doc "What is written at each limit, by Category."
  def limits(conn, name \\ "Home") do
    for limit <- conn |> budget(name) |> LazyHTML.query(".limits li"), into: %{} do
      [category] = LazyHTML.attribute(limit, "data-category")
      small = for s <- LazyHTML.query(limit, "small"), do: text(s)
      {category, Enum.join([text(LazyHTML.query(limit, ".left")) | small], ", ")}
    end
  end
end
