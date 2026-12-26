defmodule SpendingWeb.ScreensCase do
  @moduledoc """
  A walk over every screen (`SpendingWeb.Screens`) in a real browser at 1440 by 900, in
  light and dark: `walk(ctx, :small)`. Whatever a screen can open, a `<details>`, a
  `<dialog>` or a button with `aria-expanded`, is opened by itself and looked at too, so
  none of it needs a test of its own to be accessible.

  `SCREENS=1 mix test test/browser_screens_small_test.exs` puts pictures of all of them in
  `screenshots/`, to compare with `docs/look/`.
  """
  use ExUnit.CaseTemplate
  import ExUnit.Assertions
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 3]
  import SpendingWeb.AppCase, only: [start_spending: 1]
  import SpendingWeb.BrowserCase
  alias SpendingWeb.Screens

  using do
    quote do
      use SpendingWeb.BrowserCase, async: true
      import SpendingWeb.ScreensCase
      # Whoever asks for no motion is looked at here, so nothing is caught on its way.
      @moduletag :still
      @moduletag timeout: 600_000
    end
  end

  # Screens belonging to #40, #41, and #42, skipped at sizes other than 1440x900 until those land.
  @later_routes ~w(
    /transactions /review /transactions/:id
    /accounts/new /accounts/:id /accounts/:id/edit /accounts/:id/delete /accounts/:id/share /accounts/:id/transactions/new
    /categories /categories/new /categories/:id /categories/:id/delete
    /rules /rules/new /rules/:id
    /budgets /budgets/new /budgets/:id /budgets/:id/share
    /bills /bills/:id
    /goals /goals/new /goals/:id
    /forecast /net-worth /possessions/new /possessions/:id /reports /year-in-review
  )

  def later_routes, do: @later_routes

  @sizes [
    {320, 568},
    {568, 320},
    {768, 1024},
    {1280, 800},
    {1920, 1080},
    {3840, 2160}
  ]

  def sizes, do: @sizes

  def walk(%{conn: page} = ctx, size) do
    assert @later_routes -- Screens.routes() == []
    viewport = ctx[:viewport] || %{width: 1440, height: 900}
    app = start_spending(serve: true)
    user = Screens.fill(app, size)

    paths =
      user
      |> Screens.addresses(size)
      |> maybe_skip_later(viewport)

    page = browser_sign_in(page, app, user.name)

    wrong =
      for path <- paths, what <- look(page, app, path, size) do
        "#{path}: #{what}"
      end

    assert wrong == [], Enum.join(Enum.uniq(wrong), "\n")
  end

  @doc "Walks the responsive screens across every viewport in `sizes/0`, in light and dark."
  def walk_sizes(%{conn: page}, size) do
    assert @later_routes -- Screens.routes() == []
    app = start_spending(serve: true)
    user = Screens.fill(app, size)
    paths = user |> Screens.addresses(size) |> Enum.reject(&(Screens.route(&1) in @later_routes))
    page = browser_sign_in(page, app, user.name)

    wrong =
      for path <- paths, what <- look_sizes(page, app, path, size) do
        "#{path}: #{what}"
      end

    assert wrong == [], Enum.join(Enum.uniq(wrong), "\n")
  end

  defp maybe_skip_later(paths, %{width: 1440, height: 900}), do: paths

  defp maybe_skip_later(paths, _viewport) do
    Enum.reject(paths, &(Screens.route(&1) in @later_routes))
  end

  defp look_sizes(page, app, path, size) do
    page |> visit(app.url <> path) |> assert_live()
    initial = check_all_sizes(page, path, size, "")

    opened =
      if ask(page, open_all()) > 0 do
        assert_live(page)
        ask(page, "new Promise(done => setTimeout(() => done(true), 150))")
        for what <- check_all_sizes(page, path, size, "+opened"), do: "opened: " <> what
      else
        []
      end

    dialogs =
      for id <- ask(page, "[...document.querySelectorAll('dialog')].map(d => d.id)"),
          !Process.put({:looked_at, id}, true),
          w <- dialog_sizes(page, id, path, size) do
        "##{id}: #{w}"
      end

    initial ++ opened ++ dialogs
  end

  defp dialog_sizes(page, id, path, size) do
    ask(page, "document.getElementById('#{id}').showModal(), true")
    wrong = check_all_sizes(page, path, size, "+" <> id)
    ask(page, "document.getElementById('#{id}').close(), true")
    wrong
  end

  defp check_all_sizes(page, path, size, suffix) do
    for {w, h} <- @sizes, what <- check_size(page, path, size, suffix, w, h) do
      "#{w}x#{h}: #{what}"
    end
  end

  defp check_size(page, path, size, suffix, w, h) do
    resize(page, w, h)
    label = "#{size}-#{w}x#{h}"
    picture(page, path <> suffix, label, "light")
    in_light = axe(page, ["color-contrast"]) ++ ask(page, layout())
    dark(page, true)
    picture(page, path <> suffix, label, "dark")
    in_dark = for what <- axe(page, ["color-contrast"]), do: "dark: " <> what
    dark(page, false)
    in_light ++ in_dark
  end

  defp resize(page, width, height) do
    PhoenixTest.Playwright.unwrap(page, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: page_id,
            method: :setViewportSize,
            params: %{viewportSize: %{width: width, height: height}}
          },
          5_000
        )

      if response[:error], do: raise("setViewportSize failed: #{inspect(response[:error])}")
      page
    end)
  end

  defp look(page, app, path, size) do
    page |> visit(app.url <> path) |> assert_live()
    picture(page, path, size, "light")
    as_it_is = checks(page)

    dark(page, true)
    picture(page, path, size, "dark")
    in_dark = for what <- axe(page, ["color-contrast"]), do: "dark: " <> what
    dark(page, false)

    opened = if ask(page, open_all()) > 0, do: opened(page, path, size), else: []

    dialogs =
      for id <- ask(page, "[...document.querySelectorAll('dialog')].map(d => d.id)"),
          do: {id, dialog(page, id, path, size)}

    as_it_is ++ in_dark ++ opened ++ for({id, wrong} <- dialogs, w <- wrong, do: "##{id}: #{w}")
  end

  defp opened(page, path, size) do
    # What the server sends once a button was clicked
    assert_live(page)
    ask(page, "new Promise(done => setTimeout(() => done(true), 150))")
    picture(page, path <> "+opened", size, "light")
    wrong = checks(page)
    dark(page, true)
    picture(page, path <> "+opened", size, "dark")
    wrong = wrong ++ axe(page, ["color-contrast"])
    dark(page, false)
    for what <- wrong, do: "opened: " <> what
  end

  # They are the same on every page, but for those that only one has.
  defp dialog(page, id, path, size) do
    if Process.put({:looked_at, id}, true) do
      []
    else
      ask(page, "document.getElementById('#{id}').showModal(), true")
      picture(page, path <> "+" <> id, size, "light")
      wrong = checks(page)
      dark(page, true)
      picture(page, path <> "+" <> id, size, "dark")
      wrong = wrong ++ axe(page, ["color-contrast"])
      dark(page, false)
      ask(page, "document.getElementById('#{id}').close(), true")
      wrong
    end
  end

  defp checks(page), do: axe(page, nil) ++ ask(page, layout())

  defp dark(page, on) do
    set = if on, do: "root.dataset.theme = 'dark'", else: "delete root.dataset.theme"
    ask(page, "(root => { #{set}; return true })(document.documentElement)")
  end

  defp axe(page, rules) do
    ask(page, File.read!("test/browser/node_modules/axe-core/axe.min.js") <> "; true")
    only = if rules, do: ", runOnly: #{Jason.encode!(rules)}", else: ""

    ask(page, """
    axe.run(document, {resultTypes: ["violations"]#{only}}).then(result => result.violations.map(
      v => `${v.id} (${v.help}): ${v.nodes.slice(0, 4).map(n =>
        n.target.join(" ") + (v.id === "color-contrast" ? ` (${n.any[0]?.message})` : "")).join(", ")}`))
    """)
  end

  defp ask(page, js) do
    me = self()
    evaluate(page, js, &send(me, {:answer, &1}))
    receive do: ({:answer, answer} -> answer)
  end

  defp open_all do
    """
    (() => {
      let opened = 0
      for (const details of document.querySelectorAll("details:not([open])")) {
        details.open = true
        opened++
      }
      for (const button of document.querySelectorAll("button[aria-expanded=false]")) {
        button.click()
        opened++
      }
      return opened
    })()
    """
  end

  # What axe doesn't look at: `docs/look.md`, and that everything has room.
  defp layout do
    """
    (() => {
      const wrong = []
      const name = element => {
        const own = element.id ? "#" + element.id : "." + (element.getAttribute("class") ?? "")
        return `${element.tagName.toLowerCase()}${own} "${element.textContent.trim().slice(0, 30)}"`
      }
      const root = document.documentElement
      if (root.scrollWidth > innerWidth) wrong.push(`is ${root.scrollWidth} wide`)

      const shown = [...document.querySelectorAll("body *")].filter(element =>
        element.checkVisibility({visibilityProperty: true}) && !element.closest(".sr-only"))

      // Whether something between it and the panel scrolls or cuts it off on purpose
      const held = element => {
        for (let up = element.parentElement; up; up = up.parentElement) {
          if (up.matches(".panel, main")) return false
          if (!["visible"].includes(getComputedStyle(up).overflowX) && !(up instanceof SVGElement)) return true
        }
      }
      for (const panel of document.querySelectorAll(".panel, main, header.top, .button, .cards a, .limits li, dialog")) {
        const box = panel.getBoundingClientRect()
        for (const element of panel.querySelectorAll("*")) {
          if (!shown.includes(element) || element.closest("title, defs, option") || held(element)) continue
          const {left, right, width} = element.getBoundingClientRect()
          if (width && (right > box.right + 1 || left < box.left - 1)) {
            wrong.push(`${name(element)} sticks out of its panel`)
            break
          }
        }
      }

      for (const control of shown.filter(element =>
        element.matches("button, .button, select, input:not([type=checkbox], [type=radio], [type=hidden]), summary"))) {
        const {height} = control.getBoundingClientRect()
        if (height < 43.5) wrong.push(`${name(control)} is ${Math.round(height)}px high`)
      }

      for (const element of shown) {
        const style = getComputedStyle(element)
        const moves = text => text.split(",").some(time => parseFloat(time) > 0.001)
        if (moves(style.transitionDuration) || (style.animationName !== "none" && moves(style.animationDuration))) {
          wrong.push(`${name(element)} moves`)
          break
        }
      }

      // The longest amounts take two lines, but never within three digits.
      for (const amount of shown.filter(element => element.matches(".amount"))) {
        for (const node of amount.childNodes) {
          const range = document.createRange()
          range.selectNodeContents(node)
          const lines = new Set([...range.getClientRects()].map(line => Math.round(line.top)))
          if (lines.size > 1) {
            wrong.push(`${name(amount)} breaks within its digits`)
            break
          }
        }
      }

      // A picture says what it is, and has what is in it as a table, or as links with a title.
      for (const picture of document.querySelectorAll("main svg:not([aria-hidden=true])")) {
        if (!picture.checkVisibility()) continue
        const around = picture.closest("figure, section, .month-circle")
        const text = around?.querySelector("table") || picture.querySelector("a title")
        if (!text) wrong.push(`${name(picture)} has no text form`)
      }
      return wrong
    })()
    """
  end

  defp picture(page, path, size, mode) do
    if System.get_env("SCREENS") do
      name =
        path |> String.replace(~r/[0-9a-f-]{36}/, "id") |> String.replace(~r/[^a-z0-9+]+/i, "-")

      # Several may be of one page.
      n = Process.get({:shot, name, mode}, 0)
      Process.put({:shot, name, mode}, n + 1)
      file = "screens-#{size}-#{name}#{if n > 0, do: "-#{n}"}-#{mode}.png"
      PhoenixTest.Playwright.screenshot(page, file, full_page: true)
    end
  end
end
