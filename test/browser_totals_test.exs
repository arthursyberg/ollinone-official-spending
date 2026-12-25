defmodule Spending.BrowserTotalsTest do
  @moduledoc "A month's Net, what is behind it, and correcting a Transfer in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Checking", "Card", "Paycheck", "Autopay", "Thanks", "Bakery"] ++
         ["Euros", "EUR", "USD", "Violin", "Jun", "May", "Jul"] ++ Spending.TimeZone.choices()

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")

    for {name, currency, transactions} <- [
          {"Checking", "USD", [{"Paycheck", "2400", 1}, {"Autopay", "-640.20", 9}]},
          {"Card", "USD", [{"Bakery", "-1130.55", 5}, {"Thanks", "640.20", 10}]},
          {"Euros", "EUR", [{"Violin", "-80", 4}]}
        ] do
      fields = [name: name, currency: currency, balance: "1000"]
      account = StandInSimpleFIN.add_account(app.simplefin, bank, fields)

      for {description, amount, day} <- transactions do
        fields = [description: description, amount: amount, on: Date.new!(2026, 6, day)]
        StandInSimpleFIN.add_transaction(app.simplefin, account, fields)
      end
    end

    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    connect_simplefin(ana, StandInSimpleFIN.setup_token(app.simplefin))
    %{page: browser_sign_in(conn, app, "ana"), mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(page, mode) do
    page
    |> assert_has(".net-total", count: 2)
    |> screen("net", mode)
    |> click_link("Month before")
    |> assert_has("#net", text: "There are no Transactions in this month.")
    |> click_link("Month after")
    |> click("[data-total=out-moved]:has-text('$640.20')")
    |> assert_has("#transactions li", count: 1)
    |> screen("behind", mode)
    |> click("#transactions a")
    |> assert_has("#other-side", text: "Thanks")
    |> screen("transfer", mode)
    |> click_button("It isn't a Transfer")
    |> assert_has("#transferred", text: "You said that this is no Transfer.")
    |> assert_live()
    |> fill_in("Find the other side, by name or amount", with: "thanks")
    |> assert_has("#other-sides li", count: 1)
    |> screen("transfer-corrected", mode)
    |> click_button("This is it")
    |> assert_has("#other-side", text: "Thanks")
    |> assert_live()
    |> click_link("Settings")
    |> assert_live()
    |> select("Day your month starts", option: "25")
    |> click_button("Save")
    |> assert_has("[role=status]", text: "Saved.")
    |> screen("month-start", mode)
    |> click_link("Overview")
    |> assert_has("#period", text: "May 25, 2026 to Jun 24, 2026")
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
