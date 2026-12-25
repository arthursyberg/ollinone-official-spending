defmodule Spending.HoldingsTest do
  @moduledoc "What an investment Account holds, when its bank sends that."
  use SpendingWeb.SyncCase, async: true

  defp holding(fields) do
    Map.merge(
      %{
        id: "HOL-#{System.unique_integer([:positive])}",
        created: 1_780_000_000,
        currency: "USD",
        cost_basis: "0.00",
        description: "Total Market",
        market_value: "100.00",
        purchase_price: "0.00",
        shares: "1.5",
        symbol: "VTI"
      },
      Map.new(fields)
    )
  end

  defp holds(ctx, holdings),
    do:
      StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, name: "IRA", holdings: holdings)

  defp path(ctx) do
    {:ok, view, _} = live(ctx.conn, "/")

    view
    |> element("#accounts a")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("href")
    |> hd()
  end

  defp holdings(ctx) do
    {:ok, view, _} = live(ctx.conn, path(ctx))

    for row <-
          view |> render() |> LazyHTML.from_document() |> LazyHTML.query("#holdings tbody tr") do
      for cell <- LazyHTML.query(row, "th, td"),
          do: cell |> LazyHTML.text() |> String.split() |> Enum.join(" ")
    end
  end

  test "lots of one holding add up, and the most valuable comes first", ctx do
    holds(ctx, [
      holding(shares: "1.5", market_value: "300.10"),
      holding(symbol: "BND", description: "Bonds", shares: "1200", market_value: "900"),
      holding(shares: "0.25", market_value: "50.05", symbol: "vti"),
      # In another currency it is another.
      holding(currency: "EUR", shares: "2", market_value: "10")
    ])

    connect(ctx)

    assert holdings(ctx) == [
             ["Bonds BND", "1,200", "$900.00"],
             ["Total Market VTI", "1.75", "$350.15"],
             ["Total Market VTI", "2", "€10.00"]
           ]

    assert shown(ctx.conn, path(ctx)) =~ "Investment"
    # Its balance is what the bank says, whatever the holdings come to.
    assert shown(ctx.conn, "/net-worth") =~ "$100.00"
  end

  test "each sync replaces them, but not one that is incomplete", ctx do
    holds(ctx, [holding([]), holding(symbol: "BND", description: "Bonds", market_value: "20")])
    connect(ctx)
    before = holdings(ctx)
    assert length(before) == 2

    holds(ctx, [])
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
    sync_now(ctx)
    assert holdings(ctx) == before

    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
    holds(ctx, nil)
    sync_now(ctx)
    assert holdings(ctx) == before

    holds(ctx, [holding(market_value: "120")])
    sync_now(ctx)
    assert holdings(ctx) == [["Total Market VTI", "1.5", "$120.00"]]

    holds(ctx, [])
    sync_now(ctx)
    assert holdings(ctx) == []
  end

  test "what the bank leaves out isn't made up", ctx do
    holds(ctx, [
      holding(symbol: "", description: "House fund", currency: "", shares: nil),
      holding(symbol: "", description: "HOUSE FUND", market_value: "50"),
      holding(symbol: "XYZ", description: "", market_value: "about 5"),
      holding(symbol: nil, description: nil),
      "nonsense"
    ])

    connect(ctx)

    assert holdings(ctx) == [
             ["HOUSE FUND", "Not given", "$150.00"],
             ["XYZ", "1.5", "Not given"]
           ]
  end

  test "only the owner sees them, as they would show what a Hidden purchase bought", ctx do
    ben = sign_in(ctx.app, "ben")
    holds(ctx, [holding([])])
    connect(ctx)
    path = path(ctx)
    share(ctx.conn, path, "ben")

    assert shown(ctx.conn, path) =~ "Total Market"
    seen = shown(ben, path)
    assert seen =~ "IRA"
    refute seen =~ "Total Market"
    refute seen =~ "Holdings"
  end
end
