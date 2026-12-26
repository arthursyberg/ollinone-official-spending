defmodule Spending.BrowserResponsiveTest do
  @moduledoc "Navigation, landscape height, month circle readability, and error pages across screen sizes."
  use SpendingWeb.BrowserCase, async: true

  import SpendingWeb.AppCase,
    only: [add_account: 2, add_transaction: 3, sign_in: 2, start_spending: 1]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)

    if ctx[:empty] do
      %{app: app, conn: conn}
    else
      %{app: app, page: browser_sign_in(conn, app, "ana")}
    end
  end

  @tag viewport: %{width: 320, height: 568}
  test "every page and tool is reachable from the menu by touch and keyboard at 320px", %{
    app: app,
    page: page
  } do
    page
    |> assert_has("[data-menu-toggle][aria-expanded=false]")
    |> evaluate("document.querySelector('.top-drawer').checkVisibility()", &refute(&1))
    |> click_button("Menu")
    |> assert_has("[data-menu-toggle][aria-expanded=true]")
    |> assert_has(".top nav a[aria-current=page]", text: "Overview")
    |> assert_has(".top nav a", text: "Reports")
    |> assert_has(".top .tools [aria-label='Sync all banks']")
    |> assert_has(".top .tools [aria-label='Search']")
    |> assert_has(".top .tools [aria-label='Switch light and dark']")
    |> assert_has(".top .tools [aria-label='Keyboard shortcuts']")
    |> assert_has(".top .tools [aria-label='Settings']")
    |> click(".top .tools [aria-label='Settings']")
    |> assert_live()
    |> assert_has("h1", text: "Settings")
    |> assert_has("[data-menu-toggle][aria-expanded=false]")
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
    |> click_button("Menu")
    |> assert_has(".top .tools [aria-label='Settings'][aria-current=page]")
    # Escape closes the menu and returns focus to the menu button.
    |> press(".top", "Escape")
    |> assert_has("[data-menu-toggle][aria-expanded=false]:focus")
    # Enter opens it again by keyboard.
    |> press("[data-menu-toggle]", "Enter")
    |> assert_has("[data-menu-toggle][aria-expanded=true]")
    # Sign-in callback and error pages fit without sideways scrolling.
    |> visit(app.url <> "/auth/callback")
    |> assert_has("h1", text: "Sign-in didn't work")
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
    |> visit(app.url <> "/nothing")
    |> assert_has("h1", text: "There's nothing here")
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
  end

  @tag viewport: %{width: 568, height: 320}
  test "on a phone held sideways the bar leaves at least two thirds of the height", %{page: page} do
    page
    |> evaluate(
      "document.querySelector('header.top').getBoundingClientRect().bottom <= window.innerHeight / 3",
      &assert(&1)
    )
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
  end

  @tag :empty
  @tag viewport: %{width: 320, height: 568}
  test "the month circle and Left to Spend fit and can be read at 320px with a very large amount",
       %{
         app: app,
         conn: conn
       } do
    ana = sign_in(app, "ana")
    account = add_account(ana, name: "Big")
    add_transaction(ana, account, description: "Big", amount: "999999999999.99")

    conn
    |> browser_sign_in(app, "ana")
    |> assert_has("#left .big", text: "1,000,000,000,000")
    |> evaluate(
      """
      (() => {
        const left = document.getElementById("left").getBoundingClientRect()
        const bigEl = document.querySelector("#left .big")
        const big = bigEl.getBoundingClientRect()
        const small = document.querySelector("#left small").getBoundingClientRect()
        const fontSize = parseFloat(getComputedStyle(bigEl).fontSize)
        return {
          fontSize,
          leftWidth: left.width,
          bigWidth: big.width,
          fitsX: big.left >= left.left - 1 && big.right <= left.right + 1,
          fitsY: small.bottom <= left.bottom + 1,
          noScroll: document.documentElement.scrollWidth <= window.innerWidth
        }
      })()
      """,
      fn info ->
        assert info["fontSize"] >= 9, "fontSize=#{inspect(info)}"
        assert info["fitsX"], "fitsX=#{inspect(info)}"
        assert info["fitsY"], "fitsY=#{inspect(info)}"
        assert info["noScroll"], "noScroll=#{inspect(info)}"
      end
    )
  end

  @tag viewport: %{width: 1440, height: 900}
  test "at 1440px the top bar is inline without a menu button", %{page: page} do
    page
    |> evaluate("document.querySelector('[data-menu-toggle]').checkVisibility()", &refute(&1))
    |> evaluate("document.querySelector('.top nav').checkVisibility()", &assert(&1))
    |> evaluate("document.querySelector('.top .tools').checkVisibility()", &assert(&1))
  end
end
