defmodule Spending.BrowserBudgetsBillsGoalsTest do
  @moduledoc "Budgets, Bills, and Goals at 320px, including calendar readability, long Budget limits, and Goal ordering."
  use SpendingWeb.BrowserCase, async: true

  import SpendingWeb.AppCase,
    only: [
      add_account: 2,
      add_category: 2,
      add_transaction: 3,
      sign_in: 2,
      start_spending: 1
    ]

  setup %{conn: conn} do
    app = start_spending(serve: true)
    %{app: app, conn: conn}
  end

  @tag viewport: %{width: 320, height: 568}
  test "at 320px a User can tell from the bills calendar what is due on which day and get to that bill",
       %{app: app, conn: conn} do
    ana = sign_in(app, "ana")
    checking = add_account(ana, name: "Checking")

    for month <- ~w(2026-04 2026-05 2026-06) do
      add_transaction(ana, checking,
        description: "Apartment Rent",
        amount: "1450.00",
        direction: "debit",
        date: "#{month}-15"
      )
    end

    conn
    |> browser_sign_in(app, "ana")
    |> visit(app.url <> "/bills")
    |> assert_live()
    |> assert_has(".calendar a", text: "Apartment Rent")
    |> evaluate(
      """
      (() => {
        const link = document.querySelector(".calendar a")
        const rect = link.getBoundingClientRect()
        const cell = link.closest("td").getBoundingClientRect()
        return {
          width: rect.width,
          fitsCell: rect.right <= cell.right + 1 && rect.left >= cell.left - 1,
          noScroll: document.documentElement.scrollWidth <= window.innerWidth
        }
      })()
      """,
      fn info ->
        assert info["width"] >= 150, "calendar bill link too narrow: #{inspect(info)}"
        assert info["fitsCell"], "calendar bill link overflows cell: #{inspect(info)}"
        assert info["noScroll"], "page scrolls sideways: #{inspect(info)}"
      end
    )
    |> click(".calendar a", "Apartment Rent")
    |> assert_live()
    |> assert_has("h1", text: "Apartment Rent")
  end

  @tag viewport: %{width: 320, height: 568}
  test "Budget limits can be filled in at 320px with long Category names and large amounts, and shared",
       %{app: app, conn: conn} do
    ana = sign_in(app, "ana")
    _bob = sign_in(app, "bob")
    add_account(ana, name: "Checking")

    long_cat = String.slice("VeryLongCategoryNameThatShouldWrapCleanlyWithoutOverflow", 0, 50)
    add_category(ana, name: long_cat)

    page =
      conn
      |> browser_sign_in(app, "ana")
      |> visit(app.url <> "/budgets/new")
      |> assert_live()
      |> fill_in("What to call it", with: "Household Budget")

    # Fill in a large amount for the long category name
    page =
      page
      |> fill_in(long_cat, with: "1234567.89")
      |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
      |> evaluate(
        """
        (() => {
          const input = Array.from(document.querySelectorAll('.budget-form .row input'))
            .find(i => i.getAttribute('aria-label') === '#{long_cat}')
          const panel = input.closest('.panel').getBoundingClientRect()
          const rect = input.getBoundingClientRect()
          return rect.right <= panel.right + 1 && rect.width >= 90
        })()
        """,
        &assert(&1)
      )
      |> click_button("Add")
      |> assert_live()
      |> assert_has(".limits", text: "$1,234,567.89")
      |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))

    # Share the budget at 320px
    page
    |> click_link("Share")
    |> assert_live()
    |> fill_in("Username of the one to share it with", with: "bob")
    |> click_button("Share")
    |> assert_has("[role=status]", text: "bob can see it now.")
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
  end

  @tag viewport: %{width: 320, height: 568}
  test "Goals can be put in order with touch alone and with the keyboard alone", %{
    app: app,
    conn: conn
  } do
    ana = sign_in(app, "ana")
    savings = add_account(ana, name: "Savings")
    add_transaction(ana, savings, description: "Initial", amount: "500.00")

    page =
      conn
      |> browser_sign_in(app, "ana")
      |> visit(app.url <> "/goals/new")
      |> assert_live()
      |> fill_in("What you save for", with: "Emergency Fund")
      |> fill_in("How much you want to have", with: "1000")
      |> check("Savings", exact: false)
      |> click_button("Add")
      |> assert_live()
      |> visit(app.url <> "/goals/new")
      |> assert_live()
      |> fill_in("What you save for", with: "Vacation")
      |> fill_in("How much you want to have", with: "2000")
      |> check("Savings", exact: false)
      |> click_button("Add")
      |> assert_live()
      |> assert_has("#goals li:first-child h3", text: "Emergency Fund")
      |> assert_has("#goals li:last-child h3", text: "Vacation")
      |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))

    # Touch / click: move Vacation up
    page =
      page
      |> click_button("Move Vacation up")
      |> assert_has("#goals li:first-child h3", text: "Vacation")
      |> assert_has("#goals li:last-child h3", text: "Emergency Fund")

    # Keyboard alone: press Enter on Move Emergency Fund up
    page
    |> press("[aria-label='Move Emergency Fund up']", "Enter")
    |> assert_has("#goals li:first-child h3", text: "Emergency Fund")
    |> assert_has("#goals li:last-child h3", text: "Vacation")
  end
end
