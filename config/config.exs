import Config

config :spending,
  ecto_repos: [Spending.Repo],
  generators: [timestamp_type: :utc_datetime_usec, binary_id: true]

config :spending, SpendingWeb.Endpoint,
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: SpendingWeb.ErrorHTML],
    root_layout: {SpendingWeb.Layouts, :root},
    layout: false
  ],
  pubsub_server: Spending.PubSub,
  live_view: [signing_salt: "Z0SgkW6S"]

config :esbuild,
  version: "0.25.4",
  spending: [
    args:
      ~w(js/app.js css/app.css --bundle --target=es2022 --outdir=../priv/static/assets --external:/fonts/* --external:/images/*),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

config :logger, :default_formatter,
  format: "$dateT$time $metadata[$level] $message\n",
  metadata: [:request_id]

config :elixir, :time_zone_database, Tz.TimeZoneDatabase

config :phoenix, :json_library, Jason
# What never reaches the log, whatever its level. "token" is a SimpleFIN setup token.
config :phoenix, :filter_parameters, ["password", "token", "secret", "code"]

import_config "#{config_env()}.exs"
