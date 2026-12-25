defmodule SpendingWeb.Router do
  @moduledoc """
  Everything here needs a session but the sign-in callback. A new page goes in
  the `live_session`, a new plain route (a download, a form post) in the scope
  with `:session`. `/healthz` and `/ollinone/notices` are answered in the
  endpoint, before this.
  """
  use SpendingWeb, :router
  import SpendingWeb.Auth, only: [follow_hub: 2, put_locale: 2, require_session: 2]

  # 'unsafe-inline' is for style attributes, which charts use; scripts get none.
  @content_security_policy "default-src 'self'; style-src 'self' 'unsafe-inline'; " <>
                             "img-src 'self' data: blob:; object-src 'none'; " <>
                             "base-uri 'self'; form-action 'self'; frame-ancestors 'self'"

  pipeline :browser do
    plug :accepts, ["html"]
    plug SpendingWeb.Starting
    plug :fetch_session
    plug :put_locale
    plug :fetch_live_flash
    plug :put_root_layout, html: {SpendingWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers, %{"content-security-policy" => @content_security_policy}
  end

  pipeline :page do
    plug :follow_hub
  end

  pipeline :session do
    plug :require_session
  end

  scope "/", SpendingWeb do
    pipe_through [:browser, :page]

    live_session :signed_in,
      on_mount: [{SpendingWeb.Auth, :signed_in}, SpendingWeb.SyncNow],
      layout: {SpendingWeb.Layouts, :live} do
      live "/", OverviewLive
      live "/transactions", TransactionsLive
      live "/review", ReviewLive
      live "/transactions/:id", TransactionFormLive, :edit
      live "/connections", ConnectionsLive
      live "/connections/:id/disconnect", DisconnectLive
      live "/accounts/new", AccountFormLive
      live "/accounts/:id", AccountLive
      live "/accounts/:id/edit", AccountChoicesLive
      live "/accounts/:id/delete", AccountDeleteLive
      live "/accounts/:id/share", ShareLive, :account
      live "/accounts/:id/transactions/new", TransactionFormLive, :new
      live "/net-worth", NetWorthLive
      live "/possessions/new", PossessionFormLive
      live "/possessions/:id", PossessionLive
      live "/forecast", ForecastLive
      live "/bills", RecurringLive
      live "/bills/:id", RecurringOneLive
      live "/budgets", BudgetsLive
      live "/budgets/new", BudgetFormLive, :new
      live "/budgets/:id", BudgetFormLive, :edit
      live "/budgets/:id/share", ShareLive, :budget
      live "/goals", GoalsLive
      live "/goals/new", GoalFormLive, :new
      live "/goals/:id", GoalFormLive, :edit
      live "/reports", ReportsLive
      live "/year-in-review", YearInReviewLive
      live "/settings", SettingsLive
      live "/alerts", AlertsLive
      live "/categories", CategoriesLive
      live "/rules", RulesLive
      live "/rules/new", RuleFormLive, :new
      live "/rules/:id", RuleFormLive, :edit
      live "/categories/new", CategoryFormLive, :new
      live "/categories/:id", CategoryFormLive, :edit
      live "/categories/:id/delete", CategoryDeleteLive
    end
  end

  scope "/", SpendingWeb do
    pipe_through [:browser, :session]

    get "/transactions.csv", ExportController, :transactions
    get "/reports.csv", ExportController, :report_csv
    get "/reports.pdf", ExportController, :report_pdf
    get "/receipts/:id", ReceiptController, :show
  end

  scope "/", SpendingWeb do
    pipe_through :browser

    get "/auth/callback", SignInController, :callback
  end
end
