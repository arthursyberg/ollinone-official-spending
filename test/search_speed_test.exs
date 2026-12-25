defmodule Spending.SearchSpeedTest do
  @moduledoc "Search and Budgets with ten years of Transactions, some of them split, paid back, tagged or Hidden."
  use SpendingWeb.SpeedCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 4, share_budget: 3]

  # Each search, with the page loaded twice, takes about ten times the work it is compared
  # with. One that looks through all Transactions for each of them takes far more.
  @most 40

  test "stays quick, for who the Accounts belong to and for who they are shared with",
       %{ana: ana, ben: ben} = ctx do
    fields = [rolls: "true", kind: "all"]
    budget = add_budget(ana, ctx.accounts, %{"Groceries" => "100", "Gifts" => "50"}, fields)
    share_budget(ana, budget, "ben")
    # As if they had been there all along
    for {table, field} <- [{"budgets", "rolls_since"}, {"budget_limits", "since"}],
        do: TestDatabase.query!(ctx.app.database, "UPDATE #{table} SET #{field} = '2016-06-01'")

    for conn <- [ana, ben] do
      {:ok, view, _} = live(conn, "/transactions")
      view |> element("button", "More filters") |> render_click()
      groceries = option(view, "Groceries")

      for {search, found} <- [
            {%{text: "shop 39"}, true},
            {%{text: "grocer"}, true},
            {%{text: "o"}, true},
            {%{text: "no such thing"}, false},
            {%{category: groceries}, true},
            {%{tag: "holiday", least: "100"}, true},
            {%{from: "2020-01-01", to: "2020-02-01"}, true},
            # Only Ana can answer it.
            {%{review: "yes"}, conn == ana}
          ] do
        search = "?" <> URI.encode_query(Map.put(search, :account, "all"))
        {:ok, view, _} = live(conn, "/transactions" <> search)
        assert has_element?(view, "#transactions li") == found, search
        page = fn -> {:ok, _, _} = live(conn, "/transactions" <> search) end
        assert quick?(ctx.app, @most, page), search <> " is slow"
      end

      for path <- ["/budgets", "/budgets/new"] do
        page = fn -> {:ok, _, _} = live(conn, path) end
        assert quick?(ctx.app, @most, page), path <> " is slow"
      end

      # It has nearly everything the other pages do.
      page = fn -> {:ok, _, _} = live(conn, "/") end
      assert quick?(ctx.app, 2 * @most, page), "/ is slow"
    end
  end

  test "so does finding out what to tell the open pages of whoever sees much", ctx do
    path = add_transaction(ctx.ana, hd(ctx.accounts), description: "Kiosk")
    {:ok, view, _} = live(ctx.ben, path)

    # A change, telling Ben, and his page that loads again
    change = fn ->
      note = "Note #{System.unique_integer([:positive])}"
      {:ok, own, _} = live(ctx.ana, path)
      own |> form("#transaction", transaction: %{description: note}) |> render_submit()
      until(fn -> render(view) =~ note end)
    end

    assert quick?(ctx.app, @most, change)
  end
end
