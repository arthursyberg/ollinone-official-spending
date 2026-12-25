defmodule Spending.SessionsTest do
  @moduledoc """
  How a session lives on. A page load asks the Hub anyway, so what a session does
  by itself shows on open pages, and on a `conn` just back from the Hub.
  """
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    sub = StandInHub.add_user(app.hub, "ana")
    %{app: app, sub: sub, conn: sign_in(app, "ana")}
  end

  defp renewals(app) do
    app.hub
    |> StandInHub.requests(:token)
    |> Enum.count(&(&1["grant_type"] == "refresh_token"))
  end

  defp access_token_runs_out(app), do: TestClock.advance(app.clock, minute: 15)

  test "a User stays signed in for days", ctx do
    {:ok, view, _} = live(ctx.conn, "/")

    for day <- 1..5 do
      TestClock.advance(ctx.app.clock, day: 1)
      until(fn -> renewals(ctx.app) == day end)
    end

    assert render(view) =~ "Hello, ana"
    assert ctx.conn |> get("/") |> html_response(200) =~ "Hello, ana"
  end

  test "a session is not renewed while its access token is good", ctx do
    TestClock.advance(ctx.app.clock, minute: 14)
    assert ctx.conn |> get("/") |> response(200)
    assert renewals(ctx.app) == 0
  end

  test "requests arriving together renew a session once", ctx do
    access_token_runs_out(ctx.app)
    StandInHub.delay_refresh(ctx.app.hub, 100)

    statuses =
      1..5
      |> Enum.map(fn _ -> Task.async(fn -> get(ctx.conn, "/").status end) end)
      |> Task.await_many(60_000)

    assert statuses == [200, 200, 200, 200, 200]
    assert renewals(ctx.app) == 1
  end

  test "a failing Hub keeps the session for the next try", ctx do
    access_token_runs_out(ctx.app)

    for failure <- [:server_error, :no_answer] do
      StandInHub.fail_refresh(ctx.app.hub, failure)
      assert ctx.conn |> get("/") |> response(503)
    end

    StandInHub.fail_refresh(ctx.app.hub, nil)
    assert ctx.conn |> get("/") |> response(200)
  end

  test "an open page outlasts a failing Hub", ctx do
    {:ok, view, _} = live(ctx.conn, "/")
    StandInHub.fail_refresh(ctx.app.hub, :server_error)
    access_token_runs_out(ctx.app)
    until(fn -> renewals(ctx.app) > 1 end)
    assert render(view) =~ "Hello, ana"
  end

  for {what, shut_out} <- [Restricted: :restrict, deleted: :delete_user] do
    test "a #{what} User is refused once their access token runs out", ctx do
      apply(StandInHub, unquote(shut_out), [ctx.app.hub, ctx.sub])
      assert ctx.conn |> get("/") |> response(200)

      access_token_runs_out(ctx.app)
      assert ctx.conn |> get("/") |> redirected_to() =~ ctx.app.hub.issuer <> "/authorize"
    end

    test "a page a #{what} User has open closes", ctx do
      {:ok, view, _} = live(ctx.conn, "/?month=2026-05")
      apply(StandInHub, unquote(shut_out), [ctx.app.hub, ctx.sub])
      refute_redirected(view, "/?month=2026-05")

      access_token_runs_out(ctx.app)
      # Loading it again leads to the Hub, which refuses.
      assert_redirect(view, "/?month=2026-05", 10_000)
    end
  end

  test "a session the Hub ended stays ended after the Restriction is lifted", ctx do
    StandInHub.restrict(ctx.app.hub, ctx.sub)
    access_token_runs_out(ctx.app)
    assert ctx.conn |> get("/") |> redirected_to() =~ "/authorize"

    StandInHub.unrestrict(ctx.app.hub, ctx.sub)
    assert ctx.conn |> get("/") |> redirected_to() =~ "/authorize"
  end

  test "a restart keeps everyone signed in", ctx do
    stop_spending(ctx.app)
    start_spending(database: ctx.app.database, hub: ctx.app.hub)
    assert ctx.conn |> get("/") |> response(200)
  end
end
