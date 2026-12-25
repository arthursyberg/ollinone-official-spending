defmodule Spending.SignInTest do
  use SpendingWeb.AppCase, async: true

  defp start(_), do: %{app: start_spending()}
  setup :start

  # Signs in at the Hub, and returns where it sends the browser back to.
  defp come_back(conn, app, username) do
    form = app.hub.public_origin <> location(Req.get!(redirected_to(conn), redirect: false))

    form
    |> Req.post!(form: [username: username], redirect: false)
    |> location()
    |> String.replace_prefix(app.url, "")
  end

  defp location(response), do: response |> Req.Response.get_header("location") |> hd()

  test "a User opening Spending signs in through the Hub and is greeted by name", %{app: app} do
    browser = app |> TestBrowser.new() |> TestBrowser.sign_in("ana")

    assert %{at: :spending, status: 200, path: "/"} = browser
    assert browser.body =~ "Hello, ana"
  end

  test "the Hub is asked for a code with PKCE, and for a refresh token", %{app: app} do
    sign_in(app, "ana")

    assert [asked] = StandInHub.requests(app.hub, :authorize)

    assert %{
             "response_type" => "code",
             "code_challenge_method" => "S256",
             "redirect_uri" => "https://spending.hub.test/auth/callback"
           } = asked

    assert Enum.sort(String.split(asked["scope"])) == ["offline_access", "openid", "profile"]
    assert [%{"grant_type" => "authorization_code"}] = StandInHub.requests(app.hub, :token)
  end

  test "the Hub is discovered at the first sign-in, not at start, and only once", %{app: app} do
    assert StandInHub.requests(app.hub, :discovery) == []
    sign_in(app, "ana")
    sign_in(app, "ben")
    assert length(StandInHub.requests(app.hub, :discovery)) == 1
  end

  test "sign-in returns the User to the page they asked for", %{app: app} do
    browser =
      app |> TestBrowser.new() |> TestBrowser.sign_in("ana", path: "/?month=2026-05&q=a+b")

    assert %{at: :spending, status: 200, path: "/?month=2026-05&q=a+b"} = browser
  end

  test "sign-in never returns to another site", %{app: app} do
    browser =
      app |> TestBrowser.new() |> TestBrowser.sign_in("ana", path: "//?x=//elsewhere.test")

    assert %{at: :spending, path: "/?x=//elsewhere.test"} = browser
  end

  test "several tabs may sign in at once", %{app: app} do
    StandInHub.add_user(app.hub, "ana")
    first = get(build_conn(), "/?tab=1")
    second = get(first, "/?tab=2")

    back = get(second, come_back(first, app, "ana"))
    assert redirected_to(back) == "/?tab=1"
    assert back |> get(come_back(second, app, "ana")) |> redirected_to() == "/?tab=2"
  end

  test "a sign-in that comes back to another browser, twice, or too late is refused", %{app: app} do
    StandInHub.add_user(app.hub, "ana")
    conn = get(build_conn(), "/")
    back = come_back(conn, app, "ana")

    assert build_conn() |> get(back) |> html_response(400) =~ "Sign-in didn&#39;t work"

    done = get(conn, back)
    assert redirected_to(done) == "/"
    assert done |> get(back) |> response(400)

    late = get(build_conn(), "/")
    back = come_back(late, app, "ana")
    TestClock.advance(app.clock, minute: 10)
    assert late |> get(back) |> response(400)
  end

  test "a sign-in the Hub gives an error for says so" do
    conn = get(build_conn(), "/")
    %{"state" => state} = URI.decode_query(URI.parse(redirected_to(conn)).query)

    assert conn |> get("/auth/callback?error=access_denied&state=#{state}") |> response(400)
    assert build_conn() |> get("/auth/callback") |> response(400)
  end

  test "while the Hub is starting, Spending says so, and the next try works", %{app: app} do
    StandInHub.discovery_down(app.hub, true)
    conn = get(build_conn(), "/")
    assert html_response(conn, 503) =~ "Can&#39;t reach your Hub"
    assert get_resp_header(conn, "retry-after") == ["5"]

    StandInHub.discovery_down(app.hub, false)
    assert %{status: 200} = app |> TestBrowser.new() |> TestBrowser.sign_in("ana")
  end

  test "a discovery document of another issuer is not trusted" do
    start_spending(config: [issuer: "https://hub.elsewhere.test/oidc"])
    assert build_conn() |> get("/") |> response(503)
  end

  test "a new name at the Hub shows from the next sign-in", %{app: app} do
    sub = StandInHub.add_user(app.hub, "ana")
    browser = app |> TestBrowser.new() |> TestBrowser.sign_in("ana")
    StandInHub.rename_user(app.hub, sub, "anna")

    assert TestBrowser.open(browser, "/").body =~ "Hello, anna"
  end
end
