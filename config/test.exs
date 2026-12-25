import Config

# Each test starts a whole Spending of its own (test/support/app_case.ex).
config :spending, many_instances: true

# A locale that marks what is written as `Spending.Locale` says, and texts from `gettext`:
# what has no marks went past them (test/support/polish_case.ex).
config :spending,
  mark_texts: true,
  more_locales: %{
    "en-XA" => %{
      "decimal" => "·",
      "group" => "¦",
      "day" => for(n <- 1..12, do: "⟦{d}/#{n}/{y}⟧"),
      "short_day" => for(n <- 1..12, do: "⟦{d}/#{n}⟧"),
      "month" => for(n <- 1..12, do: "⟦#{n}/{y}⟧"),
      "time" => "⟦{h}:{m}⟧",
      "halves" => nil,
      "weekdays" => for(n <- 1..7, do: "⟦#{n}⟧"),
      "positive" => "⟦¤#⟧",
      "negative" => "⟦−¤#⟧",
      "percent" => "⟦#%⟧"
    }
  }

# On a busy machine a query waits for a connection rather than being turned away.
config :spending, Spending.Repo, queue_target: 30_000, timeout: 60_000

config :spending, SpendingWeb.Endpoint,
  url: [scheme: "https", host: "spending.hub.test", port: 443],
  # Any port: each test that serves an app to a real browser has its own.
  check_origin: ["//spending.hub.test"],
  secret_key_base: String.duplicate("test", 16),
  server: false

config :logger, level: String.to_atom(System.get_env("TEST_LOG", "critical"))

config :phoenix, :plug_init_mode, :runtime
config :phoenix, sort_verified_routes_query_params: true
config :phoenix_live_view, enable_expensive_runtime_checks: true

config :phoenix_test,
  # Not :spending, whose databases it would try to put in a sandbox.
  otp_app: :phoenix_test,
  endpoint: SpendingWeb.Endpoint,
  base_url: "https://spending.hub.test",
  playwright: [
    assets_dir: "test/browser",
    browser_pools: [[id: :default_pool, size: 2]],
    # The walks over every screen keep one for minutes.
    browser_pool_checkout_timeout: 900_000,
    # No other host can be reached, and none may be asked for.
    browser_launch_opts: [
      args: [
        "--host-resolver-rules=MAP spending.hub.test 127.0.0.1, MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"
      ]
    ],
    # Long, for a busy machine: whatever waits returns as soon as it can.
    # A test file also waits this long for one of the browsers.
    browser_launch_timeout: 600_000,
    timeout: 30_000
  ]
