defmodule SpendingWeb.HiddenCase do
  @moduledoc """
  For tests of Hidden purchases: `use SpendingWeb.HiddenCase, async: true`, with
  `SpendingWeb.Traces` and what `SpendingWeb.PendingCase` has. Ana shares her Checking and
  Savings with Ben (`ctx.ben`), who counts them in his own totals. What the bank says is
  in them never changes here, as that is the one thing he may see.
  """
  use ExUnit.CaseTemplate
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  import SpendingWeb.PendingCase
  import SpendingWeb.SyncCase
  alias Spending.{StandInSimpleFIN, TestClock}

  using do
    quote do
      use SpendingWeb.PendingCase, async: true
      import SpendingWeb.{HiddenCase, Traces}
      setup :share_with_ben
    end
  end

  # After the setup of `SpendingWeb.SyncCase`
  def share_with_ben(ctx) do
    %{app: %{clock: clock}, simplefin: sf, bank: bank, account: card} = ctx
    TestClock.set(clock, ~U[2026-06-15 12:00:00.000000Z])
    savings = StandInSimpleFIN.add_account(sf, bank, name: "Savings")
    for id <- [card, savings], do: StandInSimpleFIN.update_account(sf, id, balance: "500")
    buy(ctx, "Corner Market", amount: "-30", on: ~D[2026-06-10])
    buy(ctx, "Bookshop", amount: "-12", on: ~D[2026-06-11])
    buy(%{ctx | account: savings}, "Interest", amount: "3", on: ~D[2026-06-11])
    connect(ctx)

    ben = sign_in(ctx.app, "ben")
    own = add_account(ben, name: "Bens", starting_balance: "70")
    add_transaction(ben, own, description: "Tea", amount: "2")
    add_transaction(ben, own, description: "Gift from Mom", amount: "25", direction: "credit")

    paths =
      for name <- ["Checking", "Savings"], into: %{} do
        [path] = ctx.conn |> open("/") |> query("#accounts a") |> named(name)
        share(ctx.conn, path, "ben")
        ben |> open(path) |> element("button", "Count it in my totals") |> render_click()
        {name, path}
      end

    TestClock.advance(clock, minute: 5)
    Map.merge(ctx, %{ben: ben, paths: paths, savings: savings})
  end

  defp named(links, name) do
    for link <- links, text(link) =~ name, do: link |> LazyHTML.attribute("href") |> hd()
  end

  def hide(ctx, path, hidden \\ true) do
    ctx.conn
    |> open(path)
    |> form("#edit", edit: %{hidden: to_string(hidden)})
    |> render_submit()
  end

  def id(path), do: Path.basename(path)
  def names(conn), do: for(row <- rows(conn), do: row.name) |> Enum.sort()

  def hidden(conn) do
    for row <- conn |> open("/transactions") |> query("#transactions li"),
        text(row) =~ "Hidden",
        do: row |> LazyHTML.query("a b:first-child") |> Enum.at(0) |> text()
  end

  def ring(ctx, fields \\ []) do
    id = buy(ctx, "ZQX RING SHOP 0042", [amount: "-90"] ++ fields)
    sync_now(ctx)
    id
  end
end
