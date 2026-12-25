defmodule Spending.SearchSpeedTest do
  @moduledoc "Search with ten years of Transactions, some of them split, paid back, tagged or Hidden."
  use SpendingWeb.SpeedCase, async: true

  # Each search, with the page loaded twice, takes about ten times the work it is compared
  # with. One that looks through all Transactions for each of them takes far more.
  @most 40

  test "stays quick, for who the Accounts belong to and for who they are shared with",
       %{ana: ana} = ctx do
    for conn <- [ana, ctx.ben] do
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
    end
  end
end
