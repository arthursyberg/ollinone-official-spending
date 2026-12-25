import Config

# The only place that reads the environment. The Hub sets these variables
# (OllinOne docs/app-package.md); they are read at every start and never
# stored, because the addresses change when the Hub moves to another domain.
# Tests don't use this: each builds its own Spending.Config.

if config_env() != :test do
  env = fn name, dev_default ->
    if config_env() == :dev,
      do: System.get_env(name, dev_default),
      else: System.fetch_env!(name)
  end

  port = String.to_integer(System.get_env("PORT", "8080"))
  app_url = "OLLINONE_APP_URL" |> env.("http://localhost:#{port}") |> String.trim_trailing("/")
  secret = env.("OLLINONE_SECRET_MAIN", String.duplicate("0", 64))

  # Set only in the image test/seam2 builds, never by the Hub or a release.
  test_access_token_s =
    if value = System.get_env("SPENDING_TEST_ACCESS_TOKEN_SECONDS"), do: String.to_integer(value)

  config :spending, Spending.Config,
    app_url: app_url,
    database_url:
      env.("OLLINONE_POSTGRES_MAIN_URL", "postgres://postgres:postgres@localhost/spending_dev"),
    client_id: env.("OLLINONE_OIDC_CLIENT_ID", "fyi.ollinone.spending"),
    client_secret: env.("OLLINONE_OIDC_CLIENT_SECRET", "dev"),
    issuer: env.("OLLINONE_OIDC_ISSUER", "http://localhost:1/oidc"),
    discovery_url:
      env.(
        "OLLINONE_OIDC_DISCOVERY_URL",
        "http://localhost:1/oidc/.well-known/openid-configuration"
      ),
    notice_key: env.("OLLINONE_NOTICE_KEY", ""),
    secret: secret,
    default_time_zone: System.get_env("DEFAULT_TIMEZONE", "UTC"),
    test_access_token_s: test_access_token_s

  if config_env() == :dev do
    config :spending, Spending.Config, receipts_path: Path.expand("../tmp/receipts", __DIR__)
  end

  uri = URI.parse(app_url)

  config :spending, SpendingWeb.Endpoint,
    url: [scheme: uri.scheme, host: uri.host, port: uri.port],
    check_origin: [app_url],
    # Derived, so the secret itself is never the key of anything.
    secret_key_base:
      :hmac |> :crypto.mac(:sha512, secret, "secret_key_base") |> Base.encode16(case: :lower),
    http: [
      ip: if(config_env() == :dev, do: {127, 0, 0, 1}, else: {0, 0, 0, 0}),
      port: port,
      # The Hub kills the container 10 s after SIGTERM.
      thousand_island_options: [shutdown_timeout: 3_000]
    ]
end
