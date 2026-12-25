defmodule SpendingWeb.Router do
  use SpendingWeb, :router

  # /healthz and /ollinone/notices are answered in the endpoint, before this.

  pipeline :browser do
    plug :accepts, ["html"]
    plug SpendingWeb.Starting
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SpendingWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  scope "/", SpendingWeb do
    pipe_through :browser

    live "/", OverviewLive
  end
end
