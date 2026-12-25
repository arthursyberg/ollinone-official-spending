defmodule Spending.BrowserRecurringTest do
  @moduledoc "Bills and paychecks in a real browser."
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.RecurringCase, only: [repeat: 4, repeat: 5]

  @own ["ana", "Internet", "Streaming", "Rent", "City Power", "Acme Payroll", "Gym", "Checking"] ++
         ~w(Mar Apr May Jun Jul)

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    page = browser_sign_in(conn, app, "ana")
    %{app: app, ana: ana, page: page, mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(%{page: page, ana: ana}, mode) do
    page =
      page
      |> click_link("Bills")
      |> assert_has("p", text: "Nothing that repeats was found yet", exact: false)
      |> screen("bills-empty", mode)

    ctx = %{conn: ana, account: add_account(ana, name: "Checking", starting_balance: "9000")}
    add_transaction(ana, ctx.account, description: "Shoes", date: "2025-11-02")
    repeat(ctx, "Internet", ["65"], ~w(2026-03-27 2026-04-27 2026-05-27))
    repeat(ctx, "Streaming", ~w(16 16 18), ~w(2026-04-19 2026-05-19 2026-06-15))
    repeat(ctx, "Rent", ["1650"], ~w(2026-04-01 2026-05-01 2026-06-01))
    repeat(ctx, "City Power", ~w(80 86 92), ~w(2026-03-22 2026-04-22 2026-05-22))
    repeat(ctx, "Gym", ["30"], ~w(2026-03-05 2026-04-05 2026-05-05))
    repeat(ctx, "Acme Payroll", ["2650"], ~w(2026-05-08 2026-05-22 2026-06-05), "credit")

    page
    |> click_link("Bills")
    |> assert_has("#coming-up li", count: 6)
    |> screen("bills", mode)
    |> click_link("#bills a", "Gym")
    |> assert_has("h2", text: "Correct it")
    |> assert_live()
    |> fill_in("How much you expect to pay", with: "x")
    |> click_button("Save")
    |> assert_has(".error")
    |> screen("bill", mode)
    |> click_button("Not recurring")
    |> assert_has("#dismissed", text: "Gym")
    |> assert_live()
    |> click_link("#dismissed a", "Gym")
    |> assert_has("button", text: "Bring it back")
    |> screen("bill-dismissed", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx, ctx.mode))
end
