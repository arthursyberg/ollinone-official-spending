defmodule Spending.FollowsHubTest do
  @moduledoc """
  Spending has no sign-out of its own: it follows whoever is signed in to the Hub
  in the browser. The Hub doesn't say when that changes, so every page load asks.
  """
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    sub = StandInHub.add_user(app.hub, "ana")
    StandInHub.add_user(app.hub, "ben")
    %{app: app, sub: sub, browser: app |> TestBrowser.new() |> TestBrowser.sign_in("ana")}
  end

  defp renewals(app) do
    app.hub
    |> StandInHub.requests(:token)
    |> Enum.count(&(&1["grant_type"] == "refresh_token"))
  end

  test "a page load asks the Hub, which answers without its form", ctx do
    asked = length(StandInHub.requests(ctx.app.hub, :authorize))
    browser = TestBrowser.open(ctx.browser, "/")

    assert %{at: :spending, status: 200} = browser
    assert browser.body =~ "Hello, ana"
    assert length(StandInHub.requests(ctx.app.hub, :authorize)) == asked + 1
  end

  test "after another User signs in at the Hub, a page load opens Spending as them", ctx do
    browser = ctx.browser |> TestBrowser.sign_in_at_hub("ben") |> TestBrowser.open("/")
    assert browser.body =~ "Hello, ben"
    refute browser.body =~ "ana"
  end

  test "after signing out of the Hub, every page load leads to its sign-in page", ctx do
    StandInHub.sign_out(ctx.app.hub, ctx.sub)

    browser = TestBrowser.open(ctx.browser, "/")
    assert %{at: :hub, status: 200} = browser
    assert %{at: :hub, status: 200} = browser = TestBrowser.open(browser, "/")

    assert TestBrowser.sign_in(browser, "ben").body =~ "Hello, ben"
  end

  test "a page load keeps the same User's session, so their open pages carry on", ctx do
    browser = ctx.app |> TestBrowser.new() |> TestBrowser.sign_in("ana", follow: false)
    {:ok, open_page, _} = live(browser.conn, "/")
    for _ <- 1..2, reduce: browser, do: (browser -> TestBrowser.open(browser, "/"))

    TestClock.advance(ctx.app.clock, minute: 16)
    until(fn -> renewals(ctx.app) == 1 end)
    assert render(open_page) =~ "Hello, ana"
  end

  test "another User's page load ends the session, and its open pages with it", ctx do
    browser = ctx.app |> TestBrowser.new() |> TestBrowser.sign_in("ana", follow: false)
    {:ok, open_page, _} = live(browser.conn, "/")

    browser
    |> TestBrowser.open("/")
    |> TestBrowser.sign_in_at_hub("ben")
    |> TestBrowser.open("/")

    TestClock.advance(ctx.app.clock, minute: 16)
    assert_redirect(open_page, "/", 10_000)
  end

  test "a page load gives the refresh token it replaces back to the Hub", ctx do
    for _ <- 1..3, reduce: ctx.browser, do: (browser -> TestBrowser.open(browser, "/"))
    until(fn -> StandInHub.refresh_tokens_for(ctx.app.hub, ctx.sub) == 1 end)
  end

  test "with the Hub unreachable, a signed-in browser still opens Spending", ctx do
    # Known addresses are kept, so only a new start has to ask for them.
    stop_spending(ctx.app)
    app = start_spending(database: ctx.app.database, hub: ctx.app.hub)
    StandInHub.discovery_down(app.hub, true)

    assert %{at: :spending, status: 200} = TestBrowser.open(ctx.browser, "/")
    assert %{status: 503} = app |> TestBrowser.new() |> TestBrowser.open("/")

    TestClock.advance(app.clock, minute: 16)
    assert %{status: 503} = TestBrowser.open(ctx.browser, "/")

    StandInHub.discovery_down(app.hub, false)
    assert %{at: :spending, status: 200} = TestBrowser.open(ctx.browser, "/")
  end

  test "a Restricted User loading a page is refused by the Hub", ctx do
    StandInHub.restrict(ctx.app.hub, ctx.sub)
    assert %{at: :hub, status: 403} = TestBrowser.open(ctx.browser, "/")
  end
end
