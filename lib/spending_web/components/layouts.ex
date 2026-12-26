defmodule SpendingWeb.Layouts do
  @moduledoc "What is around a page: `<Layouts.app page={:overview} title={...}>` for one, `message` for a dead end."
  use SpendingWeb, :html

  embed_templates "layouts/*"

  @doc "Around every live page: what a button at the top of it did."
  def live(assigns) do
    ~H"""
    {@inner_content}
    <div id="said" role="status">
      <p :if={said = Phoenix.Flash.get(@flash, :info)}>
        {said}
        <.icon_button icon="close" label={gettext("Close")} phx-click="lv:clear-flash" />
      </p>
    </div>
    """
  end

  @doc "The frame of every signed-in page. `page` is where it belongs, one of those in `pages/0`."
  attr :page, :atom, required: true
  attr :title, :string, required: true, doc: "the page's name, for screen readers"
  slot :inner_block, required: true

  def app(assigns) do
    {main, within} =
      Enum.find_value(pages(), fn {{main, _, _, _}, within} ->
        if main == assigns.page or List.keymember?(within, assigns.page, 0), do: {main, within}
      end)

    assigns = assign(assigns, main: main, within: within)

    ~H"""
    <header class="top">
      <span class="brand">{gettext("Spending")}</span>
      <.icon_button
        icon="menu"
        label={gettext("Menu")}
        aria-expanded="false"
        aria-controls="top-menu"
        data-menu-toggle
      />
      <div class="top-drawer" id="top-menu">
        <nav aria-label={gettext("Pages")}>
          <.link
            :for={{{{page, path, icon, name}, _}, n} <- Enum.with_index(pages(), 1)}
            :if={page != :settings}
            navigate={path}
            aria-current={current(page, @page, @main)}
            data-shortcut={n}
          >
            <.icon name={icon} />{name}
          </.link>
        </nav>
        <div class="tools">
          <.icon_button
            icon="sync"
            label={gettext("Sync all banks")}
            phx-click="sync_all"
            data-shortcut="s"
          />
          <.link
            class="icon-button"
            navigate={~p"/transactions" <> "#find"}
            aria-label={gettext("Search")}
            title={gettext("Search")}
            data-search
            data-shortcut="f"
          >
            <.icon name="search" />
          </.link>
          <.theme_button />
          <.icon_button
            icon="keyboard"
            label={gettext("Keyboard shortcuts")}
            data-open-shortcuts
            data-shortcut="?"
          />
          <.link
            class="icon-button"
            navigate={~p"/settings"}
            aria-label={gettext("Settings")}
            title={gettext("Settings")}
            aria-current={current(:settings, @page, @main)}
            data-shortcut="9"
          >
            <.icon name="gear" />
          </.link>
        </div>
      </div>
    </header>
    <main>
      <h1 class="sr-only">{@title}</h1>
      <nav :if={@within != []} class="within" aria-label={gettext("In this part")}>
        <.link
          :for={{page, path, name, key} <- @within}
          navigate={path}
          aria-current={page == @page && "page"}
          data-shortcut={key}
        >
          {name}
        </.link>
      </nav>
      {render_slot(@inner_block)}
    </main>
    <.shortcuts />
    """
  end

  defp current(page, page, _), do: "page"
  defp current(main, _, main), do: "true"
  defp current(_, _, _), do: nil

  # The navigation, in order: `page`, path, icon and name, each with the pages within it:
  # `page`, path, name and the key that leads there, if any. Settings is an icon.
  defp pages do
    [
      {{:overview, ~p"/", "home", gettext("Overview")}, []},
      {{:transactions, ~p"/transactions", "lines", gettext("Transactions")},
       [
         {:transactions, ~p"/transactions", gettext("All Transactions"), nil},
         {:review, ~p"/review", gettext("To Review"), "r"},
         {:categories, ~p"/categories", gettext("Categories"), "c"},
         {:rules, ~p"/rules", gettext("Rules"), nil}
       ]},
      {{:budgets, ~p"/budgets", "clock", gettext("Budgets")}, []},
      {{:recurring, ~p"/bills", "calendar", gettext("Bills")}, []},
      {{:goals, ~p"/goals", "flag", gettext("Goals")}, []},
      {{:forecast, ~p"/forecast", "chart", gettext("Forecast")}, []},
      {{:net_worth, ~p"/net-worth", "bank", gettext("Net Worth")}, []},
      {{:reports, ~p"/reports", "bars", gettext("Reports")},
       [
         {:reports, ~p"/reports", gettext("Reports"), nil},
         {:year, ~p"/year-in-review", gettext("Year in review"), nil}
       ]},
      {{:settings, ~p"/settings", "gear", gettext("Settings")},
       [
         {:settings, ~p"/settings", gettext("Settings"), nil},
         {:alerts, ~p"/alerts", gettext("Alerts"), nil},
         {:connections, ~p"/connections", gettext("SimpleFIN"), nil}
       ]}
    ]
  end

  # Handled in assets/js/shortcuts.js. A key does what has it in `data-shortcut`.
  defp shortcuts(assigns) do
    assigns =
      assign(assigns, :groups, [
        {gettext("Go to"),
         for({{{_, _, _, name}, _}, n} <- Enum.with_index(pages(), 1), do: {to_string(n), name})},
        {gettext("Anywhere"),
         [
           {"f", gettext("Search")},
           {"s", gettext("Sync all banks")},
           {"d", gettext("Switch light and dark")},
           {"?", gettext("Show these shortcuts")}
         ]},
        {gettext("Where the page has it"),
         [
           {"a", gettext("Add one, such as a Transaction or a Budget")},
           {"p", gettext("Month or year before")},
           {"n", gettext("Month or year after")},
           {"u", gettext("Undo the last change")},
           {"r", gettext("To Review")},
           {"c", gettext("Categories")}
         ]}
      ])

    ~H"""
    <dialog
      id="shortcuts"
      class="panel"
      aria-labelledby="shortcuts-title"
      phx-mounted={JS.ignore_attributes("open")}
    >
      <header>
        <h2 id="shortcuts-title">{gettext("Keyboard shortcuts")}</h2>
        <.button data-close autofocus>{gettext("Close")}</.button>
      </header>
      <div class="groups">
        <section :for={{title, keys} <- @groups}>
          <h3>{title}</h3>
          <dl>
            <div :for={{key, what} <- keys}>
              <dt><kbd>{key}</kbd></dt>
              <dd>{what}</dd>
            </div>
          </dl>
        </section>
      </div>
      <label class="use">
        <input type="checkbox" data-use-shortcuts />{gettext("Use these shortcuts in this browser")}
      </label>
    </dialog>
    """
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
    <.icon_button
      icon="sun"
      label={gettext("Switch light and dark")}
      data-switch-theme
      data-shortcut="d"
    />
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
