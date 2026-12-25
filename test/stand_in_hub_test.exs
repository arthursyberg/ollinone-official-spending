defmodule Spending.StandInHubTest do
  @moduledoc "Checks the stand-in against the App Package contract, not Spending."
  use SpendingWeb.AppCase, async: true

  @client [client_id: "fyi.ollinone.spending", client_secret: "test-client-secret"]
  @redirect "https://spending.hub.test/auth/callback"
  @verifier String.duplicate("v", 43)

  setup do
    hub = start_hub()

    StandInHub.register_app(hub, Map.new([app_url: "https://spending.hub.test"] ++ @client))

    discovery = Req.get!(hub.discovery_url).body
    %{hub: hub, discovery: discovery, sub: StandInHub.add_user(hub, "ana")}
  end

  defp authorize(ctx, params \\ []) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    params =
      Keyword.merge(
        [
          client_id: @client[:client_id],
          redirect_uri: @redirect,
          response_type: "code",
          scope: "openid profile offline_access",
          state: "s",
          nonce: "n",
          code_challenge: challenge,
          code_challenge_method: "S256"
        ],
        params
      )

    Req.get!(ctx.discovery["authorization_endpoint"], params: params, redirect: false)
  end

  defp location(response), do: response |> Req.Response.get_header("location") |> hd()

  defp sign_in(ctx, username \\ "ana") do
    Req.post!(ctx.hub.public_origin <> location(authorize(ctx)),
      form: [username: username],
      redirect: false
    )
  end

  defp code(response), do: URI.decode_query(URI.parse(location(response)).query)["code"]

  defp token(ctx, form),
    do: Req.post!(ctx.discovery["token_endpoint"], form: @client ++ form, retry: false)

  defp redeem(ctx, code, verifier \\ @verifier) do
    token(ctx,
      grant_type: "authorization_code",
      code: code,
      redirect_uri: @redirect,
      code_verifier: verifier
    )
  end

  defp refresh(ctx, token), do: token(ctx, grant_type: "refresh_token", refresh_token: token)

  test "its issuer is at another origin than its discovery document", ctx do
    assert ctx.discovery["issuer"] == ctx.hub.issuer
    refute String.starts_with?(ctx.hub.discovery_url, ctx.hub.public_origin)
  end

  test "signs a User in, once per code", ctx do
    response = sign_in(ctx)
    assert location(response) =~ ~r"^https://spending.hub.test/auth/callback\?.*state=s"

    tokens = redeem(ctx, code(response)).body
    assert tokens["expires_in"] == 900

    [_, claims, _] = String.split(tokens["id_token"], ".")
    claims = claims |> Base.url_decode64!(padding: false) |> Jason.decode!()
    assert %{"nonce" => "n", "preferred_username" => "ana"} = claims
    assert claims["sub"] == ctx.sub

    userinfo =
      Req.get!(ctx.discovery["userinfo_endpoint"], auth: {:bearer, tokens["access_token"]})

    assert userinfo.body["sub"] == ctx.sub
    assert %{status: 400, body: %{"error" => "invalid_grant"}} = redeem(ctx, code(response))
  end

  test "refuses a wrong verifier, no PKCE and an unknown redirect address", ctx do
    assert %{"error" => "invalid_grant"} = redeem(ctx, code(sign_in(ctx)), "wrong").body
    assert location(authorize(ctx, code_challenge_method: "plain")) =~ "error=invalid_request"
    assert authorize(ctx, redirect_uri: "https://elsewhere.test/").status == 400
  end

  test "refresh tokens work once, and not for a Restricted or deleted User", ctx do
    first = redeem(ctx, code(sign_in(ctx))).body["refresh_token"]
    second = refresh(ctx, first).body["refresh_token"]
    assert %{"error" => "invalid_grant"} = refresh(ctx, first).body

    StandInHub.restrict(ctx.hub, ctx.sub)
    assert %{"error" => "invalid_grant"} = refresh(ctx, second).body
    assert sign_in(ctx).status == 403
    StandInHub.unrestrict(ctx.hub, ctx.sub)
    third = refresh(ctx, second).body["refresh_token"]

    StandInHub.delete_user(ctx.hub, ctx.sub)
    assert %{"error" => "invalid_grant"} = refresh(ctx, third).body
  end

  test "access tokens run out after 15 minutes", ctx do
    token = redeem(ctx, code(sign_in(ctx))).body["access_token"]
    TestClock.advance(ctx.hub.clock, minute: 15)

    assert Req.get!(ctx.discovery["userinfo_endpoint"], auth: {:bearer, token}).status == 401
  end

  test "can fail a renewal without saying anything about the User", ctx do
    token = redeem(ctx, code(sign_in(ctx))).body["refresh_token"]

    StandInHub.fail_refresh(ctx.hub, :server_error)
    assert refresh(ctx, token).status == 500

    StandInHub.fail_refresh(ctx.hub, :no_answer)
    assert_raise Req.TransportError, fn -> refresh(ctx, token) end

    StandInHub.fail_refresh(ctx.hub, nil)
    assert refresh(ctx, token).status == 200
  end
end
