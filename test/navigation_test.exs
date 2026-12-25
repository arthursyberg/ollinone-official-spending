defmodule Spending.NavigationTest do
  use SpendingWeb.SyncCase, async: true
  alias SpendingWeb.Screens

  test "every page says where it is in the navigation", %{app: app} do
    user = Screens.fill(app, :empty)

    for path <- Screens.addresses(user, :empty) do
      {:ok, view, _} = live(user.conn, path)
      assert has_element?(view, "header [aria-current]"), "#{path} is nowhere"
    end

    for {path, main, within} <- [
          {"/forecast", "Forecast", nil},
          {"/review", "Transactions", "To Review"},
          {"/categories/new", "Transactions", "Categories"},
          {"/year-in-review", "Reports", "Year in review"}
        ] do
      {:ok, view, _} = live(user.conn, path)
      assert has_element?(view, "header nav [aria-current]", main)
      if within, do: assert(has_element?(view, ".within [aria-current=page]", within))
    end

    {:ok, view, _} = live(user.conn, "/alerts")
    assert has_element?(view, "header a[href='/settings'][aria-current]")
  end

  test "without a bank, the sync button leads to where one is connected", %{app: app} do
    {:ok, view, _} = live(sign_in(app, "ben"), "/budgets")
    view |> element("button[phx-click=sync_all]") |> render_click()
    assert_redirect(view, "/connections")
  end

  test "the sync button asks the banks from any page, and says when it can't", ctx do
    connect(ctx)
    settle(ctx)
    before = asked(ctx)
    {:ok, view, _} = live(ctx.conn, "/budgets")

    press = fn ->
      settle(ctx)
      view |> element("button[phx-click=sync_all]") |> render_click()
      view |> element("#said") |> render()
    end

    assert press.() =~ "Asking your banks"
    until(fn -> asked(ctx) > before end)

    assert Enum.any?(1..30, fn _ ->
             press.() =~ "syncs are used up. The next one is possible on"
           end)
  end
end
