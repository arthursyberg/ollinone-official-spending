defmodule SpendingWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :spending

  # The Hub keeps an unused refresh token for 30 days. Every sign-in, so every
  # page load, starts the cookie's 30 days again.
  @session_options [
    store: :cookie,
    max_age: 30 * 24 * 60 * 60,
    key: "_spending",
    signing_salt: "ORwfPZ07",
    same_site: "Lax",
    secure: true
  ]

  # The Hub kills the container 10 s after SIGTERM, so open pages get 2.
  socket "/live", Phoenix.LiveView.Socket,
    websocket: [connect_info: [session: @session_options]],
    longpoll: [connect_info: [session: @session_options]],
    drainer: [batch_interval: 500, shutdown: 2_000]

  # Both before anything that could touch the database, a session or the body.
  plug SpendingWeb.Health
  plug SpendingWeb.Notices

  plug Plug.Static,
    at: "/",
    from: :spending,
    gzip: not code_reloading?,
    only: SpendingWeb.static_paths(),
    raise_on_missing_only: code_reloading?

  if code_reloading? do
    socket "/phoenix/live_reload/socket", Phoenix.LiveReloader.Socket
    plug Phoenix.LiveReloader
    plug Phoenix.CodeReloader
  end

  plug Plug.RequestId
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint]
  plug Plug.Parsers, parsers: [:urlencoded, :multipart], pass: ["*/*"]
  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug SpendingWeb.Router
end
