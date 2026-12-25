defmodule Spending.AccessTest do
  @moduledoc "Nothing but health, sign-in and Notices works without a session."
  use SpendingWeb.AppCase, async: true

  @open ["/auth/callback"]

  # Goes through the router, so that a route added without a session fails here.
  test "every route needs a session" do
    app = start_spending()

    for %{path: path, verb: verb} <- Phoenix.Router.routes(SpendingWeb.Router),
        path not in @open do
      path = String.replace(path, ~r"[:*][^/]+", Ecto.UUID.generate())
      method = if is_atom(verb) and verb != :*, do: verb, else: :get
      conn = build_conn() |> put_private(:plug_skip_csrf_protection, true)
      conn = dispatch(conn, @endpoint, method, path)

      if method == :get,
        do: assert(redirected_to(conn) =~ app.hub.issuer <> "/authorize", path),
        else: assert(conn.status == 401, "#{method} #{path}")
    end
  end

  test "health needs none" do
    start_spending()
    assert build_conn() |> get("/healthz") |> response(200)
  end

  test "a live page connects only with a session" do
    app = start_spending()
    sub = StandInHub.add_user(app.hub, "ana")
    page = app |> sign_in("ana") |> get("/")
    assert html_response(page, 200) =~ "Hello, ana"

    # Loaded, but the session ends before it connects, as when a laptop wakes up.
    StandInHub.restrict(app.hub, sub)
    TestClock.advance(app.clock, minute: 15)
    # The browser loads the page again, which leads to the Hub.
    assert {%{reason: "reload", status: 401}, _} = catch_exit(live(page))
  end

  test "the live connection is taken only from Spending's own pages" do
    start_spending()

    connect = &(build_conn() |> put_req_header("origin", &1) |> get(&2))
    own = "https://spending.hub.test"

    assert connect.("https://elsewhere.test", "/live/websocket?vsn=2.0.0").status == 403
    refute connect.(own, "/live/websocket?vsn=2.0.0").status == 403

    # Long polling, the fallback, puts its status in the body. 410 offers a new connection.
    long_poll = &json_response(connect.(&1, "/live/longpoll?vsn=2.0.0"), 200)["status"]
    assert long_poll.("https://elsewhere.test") == 403
    assert long_poll.(own) == 410
  end

  test "pages are never kept by the browser, and may load nothing from elsewhere" do
    conn = start_spending() |> sign_in("ana") |> get("/")
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "default-src 'self'"
  end

  test "an address with nothing behind it says so" do
    start_spending()

    assert build_conn() |> get("/nothing-here") |> html_response(404) =~
             "There&#39;s nothing here"
  end
end
