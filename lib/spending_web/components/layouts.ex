defmodule SpendingWeb.Layouts do
  @moduledoc "What is around a page: `<Layouts.app page={:overview} title={...}>` for one, `message` for a dead end."
  use SpendingWeb, :html

  embed_templates "layouts/*"

  @doc "The frame of every signed-in page. `page` is the current one in the navigation, if it is there."
  attr :page, :atom, default: nil
  attr :title, :string, required: true, doc: "the page's name, for screen readers"
  slot :inner_block, required: true

  def app(assigns) do
    assigns = assign(assigns, :pages, pages())

    ~H"""
    <header class="top">
      <span class="brand">{gettext("Spending")}</span>
      <nav aria-label={gettext("Pages")}>
        <.link
          :for={{page, path, icon, name} <- @pages}
          navigate={path}
          aria-current={page == @page && "page"}
        >
          <.icon name={icon} />{name}
        </.link>
      </nav>
      <div class="tools"><.theme_button /></div>
    </header>
    <main>
      <h1 class="sr-only">{@title}</h1>
      {render_slot(@inner_block)}
    </main>
    """
  end

  # The navigation, in order: `page`, path, icon and name.
  defp pages do
    [
      {:overview, ~p"/", "home", gettext("Overview")},
      {:transactions, ~p"/transactions", "lines", gettext("Transactions")},
      {:review, ~p"/review", "check", gettext("To Review")},
      {:budgets, ~p"/budgets", "clock", gettext("Budgets")},
      {:categories, ~p"/categories", "tag", gettext("Categories")},
      {:net_worth, ~p"/net-worth", "bank", gettext("Net Worth")},
      {:recurring, ~p"/bills", "calendar", gettext("Bills")},
      {:forecast, ~p"/forecast", "trend", gettext("Forecast")},
      {:goals, ~p"/goals", "flag", gettext("Goals")},
      {:settings, ~p"/settings", "wrench", gettext("Settings")}
    ]
  end

  @doc "A page that only says something, such as an error. It works without a session."
  attr :title, :string, required: true
  slot :inner_block, required: true
  slot :action

  def message(assigns) do
    ~H"""
    <header class="top">
      <span class="brand">{gettext("Spending")}</span>
      <div class="tools"><.theme_button /></div>
    </header>
    <main class="message">
      <section class="panel">
        <h1>{@title}</h1>
        <p>{render_slot(@inner_block)}</p>
        {render_slot(@action)}
      </section>
    </main>
    """
  end

  # Handled in assets/js/theme.js.
  defp theme_button(assigns) do
    ~H"""
    <.icon_button icon="sun" label={gettext("Switch light and dark")} data-switch-theme />
    """
  end

  # What the User switched to, or nil to follow the browser.
  defp theme(%{conn: conn}) do
    case Plug.Conn.fetch_cookies(conn).cookies["theme"] do
      theme when theme in ["light", "dark"] -> theme
      _ -> nil
    end
  end
end
