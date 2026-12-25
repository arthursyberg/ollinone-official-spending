import Config

# Each test starts a whole Spending of its own (test/support/app_case.ex).
config :spending, many_instances: true

config :spending, SpendingWeb.Endpoint,
  url: [scheme: "https", host: "spending.hub.test", port: 443],
  check_origin: ["https://spending.hub.test"],
  secret_key_base: String.duplicate("test", 16),
  server: false

config :logger, level: String.to_atom(System.get_env("TEST_LOG", "critical"))

config :phoenix, :plug_init_mode, :runtime
config :phoenix, sort_verified_routes_query_params: true
config :phoenix_live_view, enable_expensive_runtime_checks: true
