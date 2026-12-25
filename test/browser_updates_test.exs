defmodule Spending.BrowserUpdatesTest do
  @moduledoc "What an update leaves alone in a real browser, and a page whose connection is cut."
  use SpendingWeb.BrowserCase, async: true

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true, config: ctx[:config] || [])
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    wallet = add_account(ana, name: "Wallet", starting_balance: "100")

    %{app: app, ana: ana, wallet: wallet, page: browser_sign_in(conn, app, "ana")}
  end

  # More than fits on the screen
  defp many(%{app: %{simplefin: simplefin}} = ctx) do
    bank = StandInSimpleFIN.add_bank(simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(simplefin, bank, name: "Checking")

    for n <- 10..49 do
      StandInSimpleFIN.add_transaction(simplefin, account,
        description: "KIOSK #{n}",
        amount: "-#{n}",
        on: Date.add(~D[2026-05-01], 49 - n)
      )
    end

    connect_simplefin(ctx.ana, StandInSimpleFIN.setup_token(simplefin))
  end

  defp buy(ctx, name),
    do: add_transaction(ctx.ana, ctx.wallet, description: name, amount: "5", date: "2026-06-14")

  defp is(page, js, expected),
    do: evaluate(page, js, &assert(&1 == expected, "#{js} is #{inspect(&1)}"))

  test "typing, a selection, what is open and the place in a list all stay", ctx do
    many(ctx)

    page =
      ctx.page
      |> visit(ctx.app.url <> "/transactions?text=k")
      |> assert_live()
      |> check("Select Kiosk 30", exact: true)
      |> fill_in("New name", with: "Kettle")
      # The server isn't told of this one before it is sent.
      |> fill_in("Name to save this filter by", with: "Kio")
      |> evaluate("document.activeElement.blur()")
      |> evaluate("""
      (() => {
        const row = [...document.querySelectorAll("#transactions a")].find(a => a.innerText.includes("Kiosk 25"))
        row.focus({preventScroll: true})
        row.scrollIntoView({block: "center"})
        window.row = row
        window.top0 = row.getBoundingClientRect().top
      })()
      """)

    buy(ctx, "Kiosk New")

    page
    |> assert_has("#transactions li", text: "Kiosk New")
    |> is("Math.abs(row.getBoundingClientRect().top - top0) < 2", true)
    |> is("document.activeElement === row && row.innerText.includes('Kiosk 25')", true)
    |> is("document.querySelector('[name=\"bulk[name]\"]').value", "Kettle")
    |> is("document.querySelector('[name=\"saved[name]\"]').value", "Kio")
    |> is("document.querySelectorAll('#transactions input:checked').length", 1)
    |> click_button("Change them")
    |> assert_has("#transactions li", text: "Kettle", count: 1)
  end

  test "what is typed in a form that is only sent whole stays, and so does an open table", ctx do
    page =
      ctx.page
      |> visit(ctx.app.url <> "/alerts")
      |> assert_live()
      |> evaluate("""
      (() => {
        window.field = document.querySelector("#alert-settings input[type=text], #alert-settings input:not([type])")
        field.focus()
        field.value = "4321"
        field.blur()
        window.box = document.querySelector("#alert-settings input[type=checkbox]")
        box.click()
        window.checked0 = box.checked
      })()
      """)

    buy(ctx, "Sofa")
    cash = add_account(ctx.ana, name: "Cash", starting_balance: "5")
    add_transaction(ctx.ana, cash, description: "Car", amount: "3000", date: "2026-06-14")

    page
    |> assert_has("#alerts li", text: "3,000.00")
    |> is("field.isConnected && field.value", "4321")
    |> is("box.isConnected && box.checked === checked0", true)
    |> visit(ctx.app.url <> "/forecast")
    |> assert_live()
    |> fill_in("Amount", with: "77")
    |> evaluate(
      "document.activeElement.blur(); document.querySelector('figure details').open = true"
    )
    |> tap(fn _ -> add_account(ctx.ana, name: "Third") end)
    |> assert_has("#forecasts li", text: "Third")
    |> is("document.querySelector('[name=\"one_off[amount_text]\"]').value", "77")
    |> is("document.querySelector('figure details').open", true)
    |> visit(ctx.app.url <> "/connections")
    |> assert_live()
    |> fill_in("Setup token", with: "abc")
    |> evaluate("document.activeElement.blur()")
    |> tap(fn _ ->
      connect_simplefin(ctx.ana, StandInSimpleFIN.setup_token(ctx.app.simplefin))
    end)
    |> assert_has("p", text: "All your history is in")
    |> is("document.querySelector('[name=\"connection[token]\"]').value", "abc")
  end

  test "a page whose connection was cut has what changed meanwhile, and all that was done", ctx do
    many(ctx)

    page =
      ctx.page
      |> visit(ctx.app.url <> "/transactions?text=k")
      |> assert_live()
      |> check("Select Kiosk 30", exact: true)
      |> fill_in("New name", with: "Kettle")

    cut_off(ctx.app, fn ->
      assert_has(page, "[data-phx-main]:not(.phx-connected)")
      buy(ctx, "Kiosk New")
      refute_has(page, "#transactions li", text: "Kiosk New")
    end)

    page
    |> assert_has("#transactions li", text: "Kiosk New", timeout: 60_000)
    |> assert_live()
    |> is("document.querySelector('[name=\"bulk[name]\"]').value", "Kettle")
    |> is("document.querySelectorAll('#transactions input:checked').length", 1)

    # And from then on, it is told again.
    buy(ctx, "Kiosk Newer")

    page
    |> assert_has("#transactions li", text: "Kiosk Newer")
    |> click_button("Change them")
    |> assert_has("#transactions li", text: "Kettle", count: 1)
  end

  test "one of another User loses what they no longer see while it is cut off", ctx do
    ben = SpendingWeb.AppCase.sign_in(ctx.app, "ben")
    own = add_account(ben, name: "Bens")
    share(ben, own, "ana")
    page = ctx.page |> visit(ctx.app.url <> own) |> assert_live() |> assert_has("#shared")
    cut_off(ctx.app, fn -> stop_sharing(ben, own) end)
    assert_has(page, "h1", text: "There's nothing here", timeout: 60_000)
  end
end
