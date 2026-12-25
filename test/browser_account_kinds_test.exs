defmodule Spending.BrowserAccountKindsTest do
  @moduledoc "Kinds, money owed and groups in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "Village Bank", "Sapphire", "Mastercard", "Everyday", "Mortgage", "Our house"] ++
         Enum.map(1..12, &Calendar.strftime(Date.new!(2026, &1, 1), "%b"))

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp walk(%{conn: conn} = ctx) do
    mode = if ctx[:dark], do: "dark", else: "light"
    app = start_spending(serve: true)
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")

    for {name, balance} <- [
          {"Sapphire", "450"},
          {"Mastercard", "-61.20"},
          {"Everyday", "1200"},
          {"Mortgage", "-210000"}
        ],
        do: StandInSimpleFIN.add_account(app.simplefin, bank, name: name, balance: balance)

    conn
    |> browser_sign_in(app, "ana")
    |> click_link("Connect SimpleFIN")
    |> assert_live()
    |> fill_in("Setup token", with: StandInSimpleFIN.setup_token(app.simplefin))
    |> click_button("Connect")
    |> assert_has("[role=status]", text: "All your history is in")
    |> click_link("Overview")
    |> click_link("Mortgage")
    |> assert_live()
    |> click_link("Change")
    |> assert_live()
    |> fill_in("Group, if you want one", with: "Our house")
    |> screen("account-choices", mode)
    |> click_button("Save")
    |> assert_has("#balance", text: "$210,000.00 owed")
    |> click_link("Overview")
    |> assert_has("#accounts h3", text: "Our house")
    |> screen("account-kinds", mode)
    |> click_link("Sapphire")
    |> assert_has(".to-review")
    |> screen("account-to-review", mode)
    |> click_button("I don't owe it")
    |> assert_has("#balance", text: "$450.00 in credit")
    |> screen("account-flipped", mode)
  end

  test("every screen is in the look, accessible and ready for translation", ctx, do: walk(ctx))

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx))
end
