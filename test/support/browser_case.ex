defmodule SpendingWeb.BrowserCase do
  @moduledoc """
  For what only a real browser shows: `use SpendingWeb.BrowserCase, async: true`.
  Headless Chromium through Playwright, on the seam 1 setup.

      app = start_spending(serve: true)
      page = conn |> browser_sign_in(app, "ana") |> visit(app.url <> "/")

  `conn` is a fresh browser window, driven with `PhoenixTest` and
  `PhoenixTest.Playwright`. Always `visit` a full address, as each app has its
  own. `@tag :dark` opens it in dark mode, and `@tag :still` with reduced motion.

  Every screen gets `assert_accessible/1` in both modes and `assert_translated/2`.
  `screenshot(conn, "name.png")` puts a picture in `screenshots/` to look at.
  """
  use ExUnit.CaseTemplate
  import ExUnit.Assertions
  import PhoenixTest
  import PhoenixTest.Playwright, only: [evaluate: 2, evaluate: 3]
  alias PhoenixTest.Playwright
  alias Spending.StandInHub

  using opts do
    quote do
      import PhoenixTest

      import PhoenixTest.Playwright,
        only: [
          click: 2,
          click: 3,
          click: 4,
          drag: 3,
          evaluate: 2,
          evaluate: 3,
          press: 3,
          screenshot: 2,
          type: 3,
          with_dialog: 3
        ]

      import SpendingWeb.AppCase, except: [sign_in: 2]
      import SpendingWeb.BrowserCase
      alias Spending.{StandInHub, StandInSimpleFIN, TestClock}

      @moduletag Keyword.delete(unquote(opts), :async)
    end
  end

  setup_all context do
    start_playwright()
    Playwright.Case.do_setup_all(context)
  end

  setup context do
    context
    |> Map.put(:browser_context_opts,
      ignore_https_errors: true,
      viewport: context[:viewport] || %{width: 1440, height: 900},
      has_touch: context[:touch] || false,
      color_scheme: if(context[:dark], do: :dark, else: :light),
      reduced_motion: if(context[:still], do: "reduce", else: "no-preference")
    )
    |> Playwright.Case.do_setup()
  end

  @doc "Signs in on the Hub's own page. Ends on the Overview."
  def browser_sign_in(conn, app, username) do
    StandInHub.sub(app.hub, username) || StandInHub.add_user(app.hub, username)

    conn
    |> visit(app.url <> "/")
    |> fill_in("Username", with: username)
    |> click_button("Sign in")
    |> assert_live()
  end

  @doc "Waits until the live page is connected."
  def assert_live(conn), do: assert_has(conn, "[data-phx-main].phx-connected")

  @doc "Checks the page with axe, as it is now. Contrast is part of it, so do it in light and dark."
  def assert_accessible(conn) do
    evaluate(conn, File.read!("test/browser/node_modules/axe-core/axe.min.js") <> "; true")

    # Colors on their way from one to another aren't what is checked.
    evaluate(
      conn,
      "Promise.allSettled(document.getAnimations().map(a => a.finished)).then(() => true)"
    )

    evaluate(
      conn,
      """
      axe.run(document, {resultTypes: ["violations"]}).then(result => result.violations.map(
        v => `${v.id} (${v.help}): ${v.nodes.map(n => n.target.join(" ")).join(", ")}`))
      """,
      &assert(&1 == [], "accessibility:\n" <> Enum.join(&1, "\n"))
    )
  end

  @doc """
  Checks that every text on the page, labels and tooltips included, went through
  `gettext`, by looking for it in `priv/gettext/default.pot` (so run
  `mix gettext.extract` first). `data` lists texts that are the test's own.
  """
  def assert_translated(conn, data \\ []) do
    {whole, parts} = messages()

    evaluate(conn, texts_js(), fn texts ->
      assert texts != []

      left =
        for text <- texts,
            not Enum.any?(whole, &Regex.match?(&1, text)),
            (parts ++ data ++ dates())
            |> Enum.sort_by(&(-String.length(&1)))
            |> Enum.reduce(text, &String.replace(&2, &1, ""))
            |> String.match?(~r/\p{L}/u),
            do: text

      assert left == [], "not from gettext: #{inspect(left)}"
    end)
  end

  defp texts_js do
    """
    (() => {
      const texts = [document.title.replace(/ · Spending$/, "")]
      const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT)
      while (walker.nextNode()) {
        if (!walker.currentNode.parentElement.closest("script, style, kbd")) texts.push(walker.currentNode.data)
      }
      for (const element of document.body.querySelectorAll("*")) {
        for (const name of ["aria-label", "aria-description", "title", "placeholder", "alt"]) {
          if (element.hasAttribute(name)) texts.push(element.getAttribute(name))
        }
      }
      return texts.map(text => text.replace(/\\s+/g, " ").trim()).filter(Boolean)
    })()
    """
  end

  # Written by `Spending.Locale`. That dates come from there is for test/polish_*.
  defp dates do
    for day <- Date.range(~D[2026-01-01], ~D[2026-12-31]),
        text <- [Calendar.strftime(day, "%b"), Calendar.strftime(day, "%a")],
        uniq: true,
        do: text
  end

  @doc "Resizes the Playwright viewport to `width` by `height` CSS pixels."
  def resize(page, width, height) do
    Playwright.unwrap(page, fn %{page_id: page_id} ->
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

  # Those with a %{value} in them, as patterns for a whole text, and the others.
  defp messages do
    all =
      for message <- Expo.PO.parse_file!("priv/gettext/default.pot").messages,
          id <- [message.msgid, Map.get(message, :msgid_plural)],
          id,
          do: id |> IO.iodata_to_binary() |> String.replace(~r/\s+/, " ")

    {with_values, plain} = Enum.split_with(all, &(&1 =~ "%{"))

    patterns =
      for id <- with_values do
        ~r/%\{\w+\}/
        |> Regex.split(id)
        |> Enum.map_join(".+", &Regex.escape/1)
        |> then(&Regex.compile!("^" <> &1 <> "$", "u"))
      end

    {patterns, plain}
  end

  # Once for the whole run, and only when a browser test runs.
  defp start_playwright do
    :global.trans({__MODULE__, self()}, fn ->
      unless Process.whereis(__MODULE__) do
        build_assets()
        {:ok, supervisor} = DynamicSupervisor.start_link(strategy: :one_for_one, name: __MODULE__)
        Process.unlink(supervisor)
        {:ok, _} = Application.ensure_all_started(:phoenix_test_playwright)
        {:ok, _} = DynamicSupervisor.start_child(supervisor, Playwright.Supervisor)
      end
    end)
  end

  # `mix assets.build`, unless it was done since the last change.
  defp build_assets do
    built = "priv/static/assets/js/app.js"
    sources = Path.wildcard("{assets,lib}/**/*.{js,css,ex}")
    newest = sources |> Enum.map(&File.stat!(&1).mtime) |> Enum.max()

    unless File.exists?(built) and File.stat!(built).mtime >= newest do
      0 = Esbuild.install_and_run(:spending, [])
    end
  end
end
