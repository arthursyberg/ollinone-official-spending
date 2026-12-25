defmodule Spending.BrowserEditsTest do
  @moduledoc "Changing Transactions from a bank in a real browser, one and many."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Checking", "Bakery", "Market", "Bread", "SQ *", "BAKERY"] ++
         ["Food", "picnic", "june", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, balance: "1000")

    for {description, on} <- [
          {"SQ *BAKERY 1234", ~D[2026-06-14]},
          {"Market", ~D[2026-06-13]},
          {"SQ *BAKERY 1234", ~D[2026-06-12]}
        ] do
      fields = [description: description, amount: "-4.50", on: on]
      StandInSimpleFIN.add_transaction(app.simplefin, account, fields)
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
    |> click_link("header nav a", "Transactions")
    |> assert_live()
    |> click("#transactions li:first-child a")
    |> assert_has("#bank", text: "SQ *BAKERY 1234")
    |> assert_live()
    |> fill_in("Name", with: "Bread")
    |> choose("All 2 with the same name")
    |> select("Category", option: "Groceries")
    |> fill_in("Tags, with commas between", with: "picnic, june")
    |> screen("transaction-edit", mode)
    |> click_button("Save")
    |> assert_has("#transactions a", text: "Bread", count: 2)
    |> assert_has("#undo", text: "Undo the change to 2 Transactions")
    |> assert_live()
    |> click_button("Select all shown")
    |> assert_has("#transactions :checked", count: 3)
    |> uncheck("Select Market")
    |> assert_has(".bulk legend", text: "Change 2 Transactions")
    |> check("Select Market")
    |> assert_has(".bulk legend", text: "Change 3 Transactions")
    |> uncheck("Select Market")
    |> assert_has(".bulk legend", text: "Change 2 Transactions")
    |> fill_in("New name", with: "Food")
    |> fill_in("Add tags, with commas between", with: "june")
    |> screen("bulk", mode)
    |> click_button("Change them")
    |> assert_has("[role=status]", text: "2 Transactions changed.")
    |> assert_has("#transactions a", text: "Food", count: 2)
    |> refute_has("#transactions :checked")
    |> click_button("Undo the change to 2 Transactions")
    |> assert_has("[role=status]", text: "Undone.")
    |> assert_has("#transactions a", text: "Bread", count: 2)
    |> assert_has("#transactions a", text: "Market", count: 1)
    |> screen("undone", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx,
    do: walk(ctx.page, ctx.mode)
  )

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx.page, ctx.mode))
end
