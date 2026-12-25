defmodule Spending.Hub do
  @moduledoc """
  Spending as an OpenID Connect client of the Hub: the authorization code flow
  with PKCE, and the Hub's rotating refresh tokens.

  The Hub is discovered at the first use, not at start, because it may still be
  starting itself, and again after a failure. Its discovery document sits at
  another address than its issuer, so Spending fetches it itself, checks the
  issuer and hands it to `oidcc`. Every address given to the Hub is built from
  `app_url`.
  """
  require Logger
  alias Oidcc.{Authorization, ClientContext, ProviderConfiguration, Token}
  alias Spending.{Clock, Instance}

  # Must be in `oidc.redirectPaths` in apps/spending/ollinone.yaml.
  @callback_path "/auth/callback"
  @scopes ["openid", "profile", "offline_access"]
  @timeout_ms 10_000
  @request_opts %{timeout: @timeout_ms}
  # Endpoints the App calls are plain HTTP inside the Core.
  @opts %{request_opts: @request_opts, quirks: %{allow_unsafe_http: true}}

  @typedoc "What to keep, away from the URL, until the browser comes back."
  @type pending :: %{state: String.t(), nonce: String.t(), verifier: String.t()}

  @type tokens :: %{
          sub: String.t(),
          username: String.t(),
          refresh_token: String.t(),
          access_expires_at: DateTime.t()
        }

  @doc "Where to send the browser to sign in."
  @spec start_sign_in() :: {:ok, String.t(), pending} | :unavailable
  def start_sign_in do
    pending = %{state: random(), nonce: random(), verifier: random()}

    with {:ok, client} <- client(),
         {:ok, url} <-
           Authorization.create_redirect_url(client, %{
             redirect_uri: redirect_uri(),
             scopes: @scopes,
             state: pending.state,
             nonce: pending.nonce,
             pkce_verifier: pending.verifier,
             require_pkce: true
           }) do
      {:ok, IO.iodata_to_binary(url), pending}
    else
      error -> unavailable("sign-in", error)
    end
  end

  @doc "Trades the code the browser brought back for tokens."
  @spec finish_sign_in(String.t(), pending) :: {:ok, tokens} | :refused | :unavailable
  def finish_sign_in(code, pending) do
    asked_at = Clock.now()

    opts = %{
      redirect_uri: redirect_uri(),
      nonce: pending.nonce,
      pkce_verifier: pending.verifier,
      require_pkce: true
    }

    with {:ok, client} <- client(),
         {:ok, token} <- Token.retrieve(code, client, Map.merge(token_opts(), opts)),
         %{id: %{claims: %{"sub" => _}}, refresh: %{token: _}} <- token do
      {:ok, tokens(token, asked_at)}
    else
      {:error, {:http_error, status, _}} = error when status in 400..499 ->
        Logger.warning("sign-in refused by the Hub: #{inspect(reason(error))}")
        :refused

      # Another sign-in's nonce, or a token for another App.
      {:error, {:missing_claim, _, _}} = error ->
        Logger.warning("sign-in refused: #{inspect(reason(error))}")
        :refused

      error ->
        unavailable("sign-in", error)
    end
  end

  @doc "Trades a refresh token for new ones. It works once. Only `invalid_grant` means `:refused`."
  @spec renew(String.t(), String.t()) :: {:ok, tokens} | :refused | :unavailable
  def renew(refresh_token, sub) do
    asked_at = Clock.now()
    opts = Map.put(token_opts(), :expected_subject, sub)

    with {:ok, client} <- client(),
         {:ok, %{refresh: %{token: _}} = token} <- Token.refresh(refresh_token, client, opts) do
      {:ok, tokens(token, asked_at)}
    else
      # Go by the error's name, never by the status alone.
      {:error, {:http_error, _, %{"error" => "invalid_grant"}}} -> :refused
      error -> unavailable("renewal", error)
    end
  end

  @doc "Gives back a refresh token no longer used. Doesn't wait: one never given back runs out by itself."
  def revoke(refresh_token) do
    config = Instance.current().config

    Task.start(fn ->
      with {:ok, client} <- client() do
        Req.post(client.provider_configuration.revocation_endpoint,
          form: [
            token: refresh_token,
            client_id: config.client_id,
            client_secret: config.client_secret
          ],
          receive_timeout: @timeout_ms,
          retry: false
        )
      end
    end)
  end

  defp tokens(%{id: %{claims: claims}} = token, asked_at) do
    lifetime = Instance.current().config.test_access_token_s || token.access.expires || 0

    %{
      sub: claims["sub"],
      username: claims["preferred_username"] || claims["sub"],
      refresh_token: token.refresh.token,
      access_expires_at: DateTime.add(asked_at, lifetime)
    }
  end

  defp token_opts do
    %{
      request_opts: @request_opts,
      preferred_auth_methods: [:client_secret_post],
      # The Hub signs with a key it didn't have when it was discovered.
      refresh_jwks: fn _old, _kid ->
        :ets.delete(Instance.current().cache, :client)

        with {:ok, client} <- client(), do: {:ok, JOSE.JWK.to_record(client.jwks)}
      end
    }
  end

  defp client do
    %{cache: cache, config: config} = Instance.current()

    case :ets.lookup(cache, :client) do
      [{:client, client}] ->
        {:ok, client}

      [] ->
        with {:ok, client} <- discover(config) do
          :ets.insert(cache, {:client, client})
          {:ok, client}
        end
    end
  end

  defp discover(config) do
    request = [receive_timeout: @timeout_ms, retry: false, redirect: false]

    with {:ok, %{status: 200, body: %{"issuer" => issuer} = document}} <-
           Req.get(config.discovery_url, request),
         {:issuer, true} <- {:issuer, issuer == config.issuer},
         {:ok, provider} <- ProviderConfiguration.decode_configuration(document, @opts),
         {:ok, {jwks, _expiry}} <- ProviderConfiguration.load_jwks(provider.jwks_uri, @opts) do
      {:ok, ClientContext.from_manual(provider, jwks, config.client_id, config.client_secret)}
    else
      {:issuer, false} -> {:error, :another_issuer}
      {:ok, %{status: status}} -> {:error, {:http_error, status, nil}}
      {:error, _} = error -> error
    end
  end

  defp redirect_uri, do: Instance.current().config.app_url <> @callback_path
  defp random, do: Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  defp unavailable(doing, error) do
    Logger.warning("#{doing}: no proper answer from the Hub: #{inspect(reason(error))}")
    :unavailable
  end

  # An answer or a token must never reach the log.
  defp reason({:error, {:http_error, status, %{"error" => name}}}), do: {status, name}
  defp reason({:error, {:http_error, status, _}}), do: status
  defp reason({:error, error}) when is_exception(error), do: Exception.message(error)
  defp reason({:error, reason}) when is_atom(reason), do: reason
  defp reason({:error, reason}) when is_tuple(reason), do: elem(reason, 0)
  defp reason(_), do: :unexpected
end
