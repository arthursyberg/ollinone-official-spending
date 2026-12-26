defmodule Spending.BrowserShortcutsTest do
  @moduledoc "Keys that do what is on the page, pressed as someone does."
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.AppCase, only: [add_account: 2, sign_in: 2, start_spending: 1]

  setup %{conn: conn} do
    app = start_spending(serve: true)
    page = browser_sign_in(conn, app, "ana")
    %{app: app, page: assert_live(page)}
  end

  @title "h1"

  test "keys go to a page, and to its search", %{page: page} do
    page
    |> press("body", "3")
    |> assert_has(@title, text: "Budgets")
    |> press("body", "9")
    |> assert_has(@title, text: "Settings")
    |> press("body", "f")
    |> assert_has(@title, text: "Transactions")
  end

  test "f puts the cursor in the search field, on whichever page", %{app: app} = ctx do
    add_account(sign_in(app, "ana"), name: "Checking")

    ctx.page
    |> press("body", "f")
    |> assert_has("#find input[type=search]:focus")
    |> evaluate("document.activeElement.blur()")
    |> press("body", "f")
    |> assert_has("#find input[type=search]:focus")
    # And there, keys are only letters.
    |> press("#find input[type=search]", "3")
    |> press("#find input[type=search]", "?")
    |> evaluate("document.activeElement.value", &assert(&1 == "3?"))
    |> refute_has("dialog[open]")
    |> assert_has("nav a[aria-current=page]", text: "Transactions")
  end

  test "a list shows them, and they can be turned off", %{page: page} do
    page
    |> press("body", "?")
    |> assert_has("dialog[open] h2", text: "Keyboard shortcuts")
    |> evaluate("document.querySelector('[data-use-shortcuts]').checked", &assert(&1))
    # Nothing behind the list moves.
    |> press("dialog[open]", "3")
    |> assert_has("dialog[open]")
    |> press("dialog[open]", "Escape")
    |> refute_has("dialog[open]")
    |> assert_has(@title, text: "Overview")
    |> click_button("Keyboard shortcuts")
    |> uncheck("Use these shortcuts in this browser")
    |> click_button("Close")
    |> press("body", "3")
    |> press("body", "?")
    |> refute_has("dialog[open]")
    |> assert_has(@title, text: "Overview")
    # The button still opens it.
    |> click_button("Keyboard shortcuts")
    |> check("Use these shortcuts in this browser")
    |> click_button("Close")
    |> press("body", "3")
    |> assert_has(@title, text: "Budgets")
  end

  test "what the browser and screen readers do with keys stays theirs", %{page: page} do
    for keys <- ["ctrlKey", "altKey", "metaKey"], reduce: page do
      page ->
        # Whether the page took it from them
        evaluate(
          page,
          """
          !document.body.dispatchEvent(new KeyboardEvent("keydown",
            {key: "3", #{keys}: true, bubbles: true, cancelable: true}))
          """,
          &refute(&1)
        )
    end
    |> assert_has(@title, text: "Overview")
  end

  test "every key in the list does something, and none does two things", %{app: app, page: page} do
    listed = "[...document.querySelectorAll('#shortcuts kbd')].map(key => key.textContent)"
    keys = "[...document.querySelectorAll('[data-shortcut]')].map(e => e.dataset.shortcut)"

    without_shortcut =
      "[...document.querySelectorAll('[data-shortcut]')].every(e => e.matches('a[href], button') && (e.getAttribute('aria-label') || e.textContent).trim().length > 0)"

    add_account(sign_in(app, "ana"), name: "Checking")
    me = self()

    page = evaluate(page, listed, &send(me, {:listed, &1}))
    assert_receive {:listed, listed}
    assert listed == Enum.uniq(listed)

    found =
      for path <- ["/", "/transactions", "/budgets"], reduce: [] do
        all ->
          page
          |> visit(app.url <> path)
          |> assert_live()
          |> evaluate(without_shortcut, &assert(&1, "shortcut without button or link on #{path}"))
          |> evaluate(keys, &send(me, {:keys, &1}))

          assert_receive {:keys, keys}
          assert keys == Enum.uniq(keys), "two of the same on #{path}"
          keys ++ all
      end

    # Undo is there once there is something to undo.
    assert Enum.sort(Enum.uniq(["u" | found])) == Enum.sort(listed)
  end

  @tag :still
  test "with reduced motion the bar of a slow page stands still", %{page: page} do
    page
    |> evaluate("dispatchEvent(new Event('phx:page-loading-start'))")
    |> assert_has("html.loading")
    |> refute_has("canvas")
    |> assert_accessible()
  end
end
