defmodule Spending.BrowserTest do
  @moduledoc "The frame around every page, and what sign-in does in a real browser."
  use SpendingWeb.BrowserCase, async: true

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true, config: ctx[:config] || [])
    %{app: app, page: browser_sign_in(conn, app, "ana")}
  end

  defp background(page, expected) do
    evaluate(
      page,
      "getComputedStyle(document.body).backgroundColor",
      &assert(&1 == expected)
    )
  end

  test "the frame is in the look, accessible and ready for translation", %{page: page} do
    page
    |> assert_has("h1", text: "Overview")
    |> assert_has("nav a[aria-current=page]", text: "Overview")
    |> background("rgb(255, 223, 61)")
    |> assert_accessible()
    |> assert_translated(["ana"])
    |> screenshot("overview-light.png")
  end

  test "the bar that shows while a page is slow is nothing to a screen reader", ctx do
    ctx.page
    |> evaluate("dispatchEvent(new Event('phx:page-loading-start'))")
    |> assert_has("canvas")
    |> assert_accessible()
  end

  @tag :dark
  test "dark mode follows the browser", %{page: page} do
    page
    |> background("rgb(42, 31, 208)")
    |> assert_accessible()
    |> screenshot("overview-dark.png")
  end

  test "a User can switch to dark, which stays, and back", %{app: app, page: page} do
    page
    |> click_button("Switch light and dark")
    |> background("rgb(42, 31, 208)")
    |> visit(app.url <> "/")
    |> background("rgb(42, 31, 208)")
    |> click_button("Switch light and dark")
    |> background("rgb(255, 223, 61)")
  end

  test "fonts come from Spending, and nothing from another host", %{app: app, page: page} do
    page
    |> evaluate(
      """
      document.fonts.ready.then(() => [...document.fonts]
        .filter(font => font.status === "loaded").map(font => font.family.replaceAll('"', "")))
      """,
      &assert(Enum.sort(&1) == ["Archivo", "Dela Gothic One"])
    )
    |> evaluate(
      "performance.getEntriesByType('resource').map(entry => new URL(entry.name).host)",
      &assert(Enum.uniq(&1) == [URI.parse(app.url).authority])
    )
  end

  test "an open page of a Restricted User closes and shows the Hub's refusal", ctx do
    StandInHub.restrict(ctx.app.hub, StandInHub.sub(ctx.app.hub, "ana"))
    TestClock.advance(ctx.app.clock, minute: 15)
    assert_has(ctx.page, "body", text: "app_not_allowed")
  end

  @tag config: [session_check_ms: 60_000]
  test "so does one that connects again after its session ended", ctx do
    evaluate(ctx.page, "liveSocket.disconnect()")
    StandInHub.restrict(ctx.app.hub, StandInHub.sub(ctx.app.hub, "ana"))
    TestClock.advance(ctx.app.clock, minute: 15)
    evaluate(ctx.page, "liveSocket.connect()")
    assert_has(ctx.page, "body", text: "app_not_allowed")
  end

  test "pages that need no session are in the look too", %{app: app, page: page} do
    for {path, title} <- [
          {"/auth/callback", "Sign-in didn't work"},
          {"/nothing", "There's nothing here"}
        ] do
      page
      |> visit(app.url <> path)
      |> assert_has("h1", text: title)
      |> assert_accessible()
      |> assert_translated()
      |> screenshot("message#{String.replace(path, "/", "-")}.png")
    end
  end
end
