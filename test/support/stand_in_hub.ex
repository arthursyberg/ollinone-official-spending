defmodule Spending.StandInHub do
  @moduledoc """
  A stand-in for the OllinOne Hub, following the App Package contract (OllinOne
  `docs/app-package.md`) and its OpenID Connect provider (`internal/oidcprovider/`).
  Extend it rather than mocking Spending's own code.

  Like the real Hub it has two faces, each on its own port: the public one a
  browser visits (`issuer`, `public_origin`) and the internal one Apps call. The
  discovery document sits on the internal one, away from its issuer.

  It gives codes only for PKCE S256 and a registered redirect address, 15-minute
  access tokens, 1-hour RS256 ID tokens, and refresh tokens that work once.
  Restricted and deleted Users get `invalid_grant`. Time is the test's clock. A
  browser signed in to the Hub (the `hub_session` cookie) passes its sign-in page
  without a form. It also signs Notices.

  A User's `sub` is never used twice in a run, so two tests never share one.
  """
  use GenServer
  alias Spending.TestClock

  defstruct [:pid, :clock, :issuer, :public_origin, :internal_origin, :discovery_url, :notice_key]

  @redirect_paths ["/auth/callback"]
  @access_token_s 15 * 60
  @id_token_s 60 * 60
  @sign_in_s 10 * 60
  @code_s 60

  # What tests do

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  def hub(pid), do: GenServer.call(pid, :hub)

  @doc "Registers an installed App (its `Spending.Config`) as a client, as an install does."
  def register_app(hub, config) do
    app = Map.take(config, [:client_id, :client_secret, :app_url])
    update(hub, &put_in(&1.apps[config.client_id], app))
  end

  @doc "Creates a Hub User and returns their `sub`."
  def add_user(hub, username) do
    sub = Integer.to_string(System.unique_integer([:positive]) + 41)
    restore_user(hub, sub, username)
    sub
  end

  @doc "Brings a deleted User back with the same `sub`, as restoring a Hub backup would."
  def restore_user(hub, sub, username) do
    user = %{sub: sub, username: username, restricted: false}
    update(hub, &put_in(&1.users[sub], user))
  end

  def rename_user(hub, sub, username),
    do: update(hub, &put_in(&1.users[sub].username, username))

  @doc "The `sub` of the User of that name, or nil."
  def sub(hub, username) do
    read(hub, fn state ->
      Enum.find_value(state.users, fn {sub, user} -> user.username == username && sub end)
    end)
  end

  @doc "Restricts the User out of every App: sign-in refused, renewal `invalid_grant`, tokens kept."
  def restrict(hub, sub), do: update(hub, &put_in(&1.users[sub].restricted, true))
  def unrestrict(hub, sub), do: update(hub, &put_in(&1.users[sub].restricted, false))

  @doc "Deletes the User and every token of theirs. The Notice comes later: `signed_notice/3`."
  def delete_user(hub, sub) do
    update(hub, fn state ->
      drop_tokens(%{state | users: Map.delete(state.users, sub)}, &(&1.sub == sub))
    end)
  end

  @doc """
  The User signs out of the Hub in every browser. Tokens Apps hold keep working,
  as on the real Hub.
  """
  def sign_out(hub, sub), do: update(hub, &%{&1 | signed_out: MapSet.put(&1.signed_out, sub)})

  @doc "How many refresh tokens the Hub still holds for the User."
  def refresh_tokens_for(hub, sub),
    do: read(hub, fn state -> Enum.count(state.refresh, fn {_, t} -> t.sub == sub end) end)

  @doc """
  Makes renewals fail without `invalid_grant`: `:server_error` answers 500,
  `:no_answer` drops the connection, `nil` puts things back.
  """
  def fail_refresh(hub, mode), do: update(hub, &%{&1 | refresh_failure: mode})

  @doc "Waits this long before answering a renewal, so that several overlap."
  def delay_refresh(hub, ms), do: update(hub, &%{&1 | refresh_delay: ms})

  @doc "While true, the discovery document answers 503: the Hub is down or starting."
  def discovery_down(hub, down?), do: update(hub, &%{&1 | discovery_down: down?})

  @doc """
  What reached the Hub, oldest first, as maps of parameters. `kind` is
  `:authorize`, `:token` (with `"client_auth"`), `:end_session` or `:discovery`.
  """
  def requests(hub, kind),
    do: read(hub, fn state -> for {^kind, params} <- Enum.reverse(state.requests), do: params end)

  @doc """
  A Notice as the Hub sends it: `{body, headers}`. `notice` replaces fields of a
  `user.deleted`. Options: `:signature` (another header, or nil for none),
  `:key` (`:another` signs with a key the App doesn't know), `:tamper` (changes
  the body after signing) and `:raw_body` (signs and sends this instead).
  """
  def signed_notice(hub, notice \\ %{}, opts \\ []) do
    type = notice[:type] || "user.deleted"
    subject = notice[:subject] || "42"

    notice =
      Map.merge(
        %{
          id: "#{type}/#{subject}",
          type: type,
          app: "fyi.ollinone.spending",
          subject: subject,
          deletedAt: "2026-06-14T09:00:00Z",
          sentAt: "2026-06-15T09:00:00Z"
        },
        Map.new(notice)
      )

    body = opts[:raw_body] || Jason.encode!(notice)
    key = if opts[:key] == :another, do: new_notice_key(), else: read(hub, & &1.notice_key)

    signature =
      Keyword.get_lazy(opts, :signature, fn ->
        {_public, private} = key
        Base.encode64(:crypto.sign(:eddsa, :none, body, [private, :ed25519]))
      end)

    body =
      if opts[:tamper], do: String.replace(body, ~s("#{subject}"), ~s("#{subject}0")), else: body

    {body, if(signature, do: [{"ollinone-signature", signature}], else: [])}
  end

  defp new_notice_key, do: :crypto.generate_key(:eddsa, :ed25519)

  defp update(hub, fun), do: GenServer.call(hub.pid, {:run, &{:ok, fun.(&1)}})
  defp read(hub, fun), do: GenServer.call(hub.pid, {:run, &{fun.(&1), &1}})

  # State

  @impl true
  def init(opts) do
    public = listen(__MODULE__.Public)
    internal = listen(__MODULE__.Internal)
    {notice_public, _} = notice_key = new_notice_key()

    hub = %__MODULE__{
      pid: self(),
      clock: Keyword.fetch!(opts, :clock),
      public_origin: public,
      internal_origin: internal,
      issuer: public <> "/oidc",
      discovery_url: internal <> "/oidc/.well-known/openid-configuration",
      notice_key: Base.encode64(notice_public)
    }

    {:ok,
     %{
       hub: hub,
       notice_key: notice_key,
       apps: %{},
       users: %{},
       sign_ins: %{},
       codes: %{},
       refresh: %{},
       access: %{},
       signed_out: MapSet.new(),
       refresh_failure: nil,
       refresh_delay: 0,
       discovery_down: false,
       requests: []
     }}
  end

  defp listen(face) do
    {:ok, server} =
      Bandit.start_link(
        plug: {face, self()},
        ip: :loopback,
        port: 0,
        startup_log: false,
        thousand_island_options: [num_acceptors: 2]
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)
    "http://127.0.0.1:#{port}"
  end

  @impl true
  def handle_call(:hub, _from, state), do: {:reply, state.hub, state}

  def handle_call({:run, fun}, _from, state) do
    {result, state} = fun.(state)
    {:reply, result, state}
  end

  # What the faces do. Each takes and returns the state, and runs in the server.

  def log(state, kind, params), do: %{state | requests: [{kind, params} | state.requests]}

  def now(state), do: DateTime.to_unix(TestClock.now(state.hub.clock))

  def client(state, id, secret) do
    case state.apps[id] do
      %{client_secret: ^secret} = app -> app
      _ -> nil
    end
  end

  @doc "Starts a sign-in: `{:ok, id}`, `{:redirect, url}` with an error, or `:unknown_client`."
  def authorize(state, q) do
    app = state.apps[q["client_id"]]
    redirect = q["redirect_uri"]
    scope = String.split(q["scope"] || "")

    error =
      cond do
        q["response_type"] != "code" -> "unsupported_response_type"
        q["response_mode"] not in [nil, "query"] -> "invalid_request"
        q["code_challenge_method"] != "S256" or !q["code_challenge"] -> "invalid_request"
        "openid" not in scope -> "invalid_scope"
        true -> nil
      end

    cond do
      # An error page at the Hub, never a redirect.
      !app or redirect not in Enum.map(@redirect_paths, &(app.app_url <> &1)) ->
        {:unknown_client, state}

      error ->
        {{:redirect, with_query(redirect, error: error, state: q["state"])}, state}

      true ->
        id = token()

        sign_in = %{
          client_id: app.client_id,
          redirect: redirect,
          state: q["state"],
          nonce: q["nonce"],
          scope: scope,
          challenge: q["code_challenge"],
          expires: now(state) + @sign_in_s
        }

        {{:ok, id}, put_in(state.sign_ins[id], sign_in)}
    end
  end

  def signed_in(state, sub), do: if(sub not in state.signed_out, do: state.users[sub])

  @doc "Someone fills in the Hub's sign-in form. Returns the User, or nil."
  def fill_in(state, username) do
    case Enum.find(Map.values(state.users), &(&1.username == username)) do
      nil -> {nil, state}
      user -> {user, %{state | signed_out: MapSet.delete(state.signed_out, user.sub)}}
    end
  end

  def approve(state, id, user) do
    sign_in = state.sign_ins[id]

    cond do
      !sign_in or sign_in.expires <= now(state) ->
        {{:refused, 400, "sign-in request expired"}, state}

      user.restricted ->
        {{:refused, 403, "app_not_allowed"}, state}

      true ->
        code = token()
        grant = Map.merge(sign_in, %{sub: user.sub, expires: now(state) + @code_s})

        state = %{
          state
          | sign_ins: Map.delete(state.sign_ins, id),
            codes: Map.put(state.codes, code, grant)
        }

        {{:redirect, with_query(sign_in.redirect, code: code, state: sign_in.state)}, state}
    end
  end

  def grant(state, app, %{"grant_type" => "authorization_code"} = form) do
    {code, codes} = Map.pop(state.codes, form["code"])
    state = %{state | codes: codes}

    challenge =
      Base.url_encode64(:crypto.hash(:sha256, form["code_verifier"] || ""), padding: false)

    if code && code.expires > now(state) && code.client_id == app.client_id &&
         code.redirect == form["redirect_uri"] && code.challenge == challenge &&
         state.users[code.sub] do
      issue(state, code.sub, app.client_id, code.scope, code.nonce)
    else
      {{:error, "invalid_grant"}, state}
    end
  end

  def grant(state, app, %{"grant_type" => "refresh_token"} = form) do
    old = state.refresh[form["refresh_token"]]

    cond do
      !old or old.client_id != app.client_id ->
        {{:error, "invalid_grant"}, state}

      # The token survives, so lifting the Restriction works.
      state.users[old.sub].restricted ->
        {{:error, "invalid_grant"}, state}

      true ->
        %{
          state
          | refresh: Map.delete(state.refresh, form["refresh_token"]),
            access: Map.reject(state.access, fn {_, t} -> t.refresh == form["refresh_token"] end)
        }
        |> issue(old.sub, app.client_id, old.scope, nil)
    end
  end

  def grant(state, _app, _form), do: {{:error, "unsupported_grant_type"}, state}

  defp issue(state, sub, client_id, scope, nonce) do
    refresh = if "offline_access" in scope, do: token()
    access = token()
    user = state.users[sub]
    now = now(state)

    claims = %{
      iss: state.hub.issuer,
      sub: sub,
      aud: client_id,
      iat: now,
      # oidcc checks this against the machine's clock, not the test's.
      exp: max(now, System.os_time(:second)) + @id_token_s,
      preferred_username: user.username,
      name: user.username
    }

    answer = %{
      access_token: access,
      token_type: "Bearer",
      expires_in: @access_token_s,
      id_token: sign_jwt(if(nonce, do: Map.put(claims, :nonce, nonce), else: claims))
    }

    grant = %{sub: sub, client_id: client_id, scope: scope}

    state =
      put_in(
        state.access[access],
        Map.merge(grant, %{expires: now + @access_token_s, refresh: refresh})
      )

    if refresh,
      do:
        {{:ok, Map.put(answer, :refresh_token, refresh)}, put_in(state.refresh[refresh], grant)},
      else: {{:ok, answer}, state}
  end

  def userinfo(state, access) do
    with %{expires: expires, sub: sub} <- state.access[access],
         true <- expires > now(state),
         %{restricted: false} = user <- state.users[sub] do
      %{sub: sub, preferred_username: user.username, name: user.username}
    else
      _ -> nil
    end
  end

  def revoke(state, app, token) do
    case state.refresh[token] do
      %{client_id: id} when id == app.client_id ->
        %{
          state
          | refresh: Map.delete(state.refresh, token),
            access: Map.reject(state.access, fn {_, t} -> t.refresh == token end)
        }

      _ ->
        state
    end
  end

  @doc "Ends the App in every browser of the User; their Hub sign-in stays."
  def end_session(state, q) do
    # An expired hint is accepted, a forged one is not.
    claims = verify_jwt(q["id_token_hint"] || "")
    app = claims && state.apps[claims["aud"]]
    redirect = q["post_logout_redirect_uri"]

    cond do
      !app ->
        {{:refused, 400, "invalid id_token_hint"}, state}

      redirect not in [nil, app.app_url <> "/"] ->
        {{:refused, 400, "post_logout_redirect_uri not allowed"}, state}

      true ->
        mine? = &(&1.sub == claims["sub"] and &1.client_id == app.client_id)

        answer =
          if redirect,
            do: {:redirect, with_query(redirect, state: q["state"])},
            else: {:refused, 200, "signed out"}

        {answer, drop_tokens(state, mine?)}
    end
  end

  defp drop_tokens(state, match) do
    drop = &Map.reject(&1, fn {_, token} -> match.(token) end)
    %{state | refresh: drop.(state.refresh), access: drop.(state.access)}
  end

  defp token, do: Base.url_encode64(:crypto.strong_rand_bytes(24), padding: false)

  defp with_query(url, params) do
    case Enum.filter(params, fn {_, value} -> value end) do
      [] -> url
      params -> url <> "?" <> URI.encode_query(params)
    end
  end

  # ID tokens. One key for the whole run: making one takes a while.

  def jwk do
    {[e, n], _} = id_token_key()
    b64 = &Base.url_encode64(&1, padding: false)
    %{kty: "RSA", kid: "stand-in", use: "sig", alg: "RS256", e: b64.(e), n: b64.(n)}
  end

  defp id_token_key do
    :global.trans({__MODULE__, self()}, fn ->
      with nil <- :persistent_term.get(__MODULE__, nil) do
        key = :crypto.generate_key(:rsa, {2048, 65_537})
        :persistent_term.put(__MODULE__, key)
        key
      end
    end)
  end

  defp sign_jwt(claims) do
    {_, private} = id_token_key()
    b64 = &Base.url_encode64(&1, padding: false)
    header = Jason.encode!(%{alg: "RS256", kid: "stand-in", typ: "JWT"})
    input = b64.(header) <> "." <> b64.(Jason.encode!(claims))
    input <> "." <> b64.(:crypto.sign(:rsa, :sha256, input, private))
  end

  defp verify_jwt(jwt) do
    {public, _} = id_token_key()

    with [header, payload, signature] <- String.split(jwt, "."),
         {:ok, signature} <- Base.url_decode64(signature, padding: false),
         true <- :crypto.verify(:rsa, :sha256, header <> "." <> payload, signature, public) do
      payload |> Base.url_decode64!(padding: false) |> Jason.decode!()
    else
      _ -> nil
    end
  end
end

defmodule Spending.StandInHub.Internal do
  @moduledoc false
  # What an App's server calls.
  use Plug.Router, copy_opts_to_assign: :hub
  alias Spending.StandInHub, as: Hub

  plug :match
  plug Plug.Parsers, parsers: [:urlencoded]
  plug :dispatch

  get "/oidc/.well-known/openid-configuration" do
    {hub, down?} = run(conn, &{{&1.hub, &1.discovery_down}, Hub.log(&1, :discovery, %{})})

    if down?,
      do: send_resp(conn, 503, "starting"),
      else: json(conn, 200, discovery(hub.issuer, hub.internal_origin <> "/oidc"))
  end

  get("/oidc/keys", do: json(conn, 200, %{keys: [Hub.jwk()]}))

  post "/oidc/oauth/token" do
    form = conn.body_params
    {method, id, secret} = client_auth(conn, form)

    {app, failure, delay} =
      run(conn, fn state ->
        app = Hub.client(state, id, secret)
        renewing? = app && form["grant_type"] == "refresh_token"
        state = Hub.log(state, :token, Map.put(form, "client_auth", method))

        if renewing?,
          do: {{app, state.refresh_failure, state.refresh_delay}, state},
          else: {{app, nil, 0}, state}
      end)

    Process.sleep(delay)

    cond do
      !app ->
        json(conn, 401, %{error: "invalid_client"})

      failure == :server_error ->
        json(conn, 500, %{error: "server_error"})

      # Killing the connection's process is the only way to say nothing at all.
      failure == :no_answer ->
        Process.exit(self(), :kill)

      true ->
        case run(conn, &Hub.grant(&1, app, form)) do
          {:ok, tokens} -> json(conn, 200, tokens)
          {:error, error} -> json(conn, 400, %{error: error})
        end
    end
  end

  get "/oidc/userinfo" do
    with ["Bearer " <> access] <- get_req_header(conn, "authorization"),
         %{} = claims <- run(conn, &{Hub.userinfo(&1, access), &1}) do
      json(conn, 200, claims)
    else
      _ -> json(conn, 401, %{error: "invalid_token"})
    end
  end

  post "/oidc/revoke" do
    {_, id, secret} = client_auth(conn, conn.body_params)

    case run(conn, &{Hub.client(&1, id, secret), &1}) do
      nil ->
        json(conn, 401, %{error: "invalid_client"})

      app ->
        run(conn, &{:ok, Hub.revoke(&1, app, conn.body_params["token"])})
        send_resp(conn, 200, "")
    end
  end

  match(_, do: send_resp(conn, 404, ""))

  defp run(conn, fun), do: GenServer.call(conn.assigns.hub, {:run, fun})

  defp json(conn, status, body) do
    conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(body))
  end

  defp client_auth(conn, form) do
    case Plug.BasicAuth.parse_basic_auth(conn) do
      {id, secret} ->
        {"client_secret_basic", URI.decode_www_form(id), URI.decode_www_form(secret)}

      :error ->
        method = if form["client_secret"], do: "client_secret_post", else: "none"
        {method, form["client_id"], form["client_secret"]}
    end
  end

  defp discovery(issuer, internal) do
    %{
      issuer: issuer,
      authorization_endpoint: issuer <> "/authorize",
      end_session_endpoint: issuer <> "/end_session",
      token_endpoint: internal <> "/oauth/token",
      userinfo_endpoint: internal <> "/userinfo",
      introspection_endpoint: internal <> "/oauth/introspect",
      revocation_endpoint: internal <> "/revoke",
      jwks_uri: internal <> "/keys",
      response_types_supported: ["code"],
      response_modes_supported: ["query"],
      grant_types_supported: ["authorization_code", "refresh_token"],
      subject_types_supported: ["public"],
      id_token_signing_alg_values_supported: ["RS256"],
      scopes_supported: ["openid", "profile", "offline_access"],
      token_endpoint_auth_methods_supported: ["client_secret_basic", "client_secret_post"],
      code_challenge_methods_supported: ["S256"]
    }
  end
end

defmodule Spending.StandInHub.Public do
  @moduledoc false
  # What a browser visits.
  use Plug.Router, copy_opts_to_assign: :hub
  alias Spending.StandInHub, as: Hub

  plug :match
  plug :fetch_query_params
  plug :fetch_cookies
  plug Plug.Parsers, parsers: [:urlencoded]
  plug :dispatch

  get "/oidc/authorize" do
    q = conn.query_params

    case run(conn, &Hub.authorize(Hub.log(&1, :authorize, q), q)) do
      {:ok, id} -> redirect(conn, "/app-sign-in?request=" <> id)
      {:redirect, url} -> redirect(conn, url)
      :unknown_client -> send_resp(conn, 400, "unknown client or redirect_uri")
    end
  end

  # The Hub's sign-in page on the way to an App.
  get "/app-sign-in" do
    case run(conn, &{Hub.signed_in(&1, conn.cookies["hub_session"]), &1}) do
      nil -> form(conn, "/app-sign-in?request=" <> URI.encode_www_form(conn.params["request"]))
      user -> approve(conn, user)
    end
  end

  post "/app-sign-in" do
    with_user(conn, &approve/2)
  end

  # Signing in at the Hub itself, as when another User does so in the same browser.
  post "/sign-in" do
    with_user(conn, fn conn, user -> html(conn, "<p>Signed in as #{user.username}</p>") end)
  end

  get "/oidc/end_session" do
    q = conn.query_params
    answer(conn, run(conn, &Hub.end_session(Hub.log(&1, :end_session, q), q)))
  end

  match(_, do: send_resp(conn, 404, ""))

  defp run(conn, fun), do: GenServer.call(conn.assigns.hub, {:run, fun})

  defp with_user(conn, fun) do
    case run(conn, &Hub.fill_in(&1, conn.body_params["username"])) do
      nil -> send_resp(conn, 401, "unknown user")
      user -> conn |> put_resp_cookie("hub_session", user.sub, same_site: "Lax") |> fun.(user)
    end
  end

  defp approve(conn, user),
    do: answer(conn, run(conn, &Hub.approve(&1, conn.params["request"], user)))

  defp answer(conn, {:redirect, url}), do: redirect(conn, url)
  defp answer(conn, {:refused, status, text}), do: send_resp(conn, status, text)

  defp redirect(conn, url), do: conn |> put_resp_header("location", url) |> send_resp(302, "")

  defp form(conn, action) do
    html(conn, """
    <title>Sign in to your Hub</title>
    <form method="post" action="#{action}">
      <input name="username" aria-label="Username"><button>Sign in</button>
    </form>
    """)
  end

  defp html(conn, body) do
    conn |> put_resp_content_type("text/html") |> send_resp(200, "<!doctype html>" <> body)
  end
end
