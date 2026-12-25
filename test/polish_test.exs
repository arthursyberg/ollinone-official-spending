defmodule Spending.PolishTest do
  @moduledoc """
  Finds texts that skip `gettext`, and dates and amounts that skip `Spending.Locale`, by
  itself. In the locale `en-XA` (`config/test.exs`) both put marks around what they write,
  so whatever has none on any screen, and isn't what the User wrote, went past them.
  """
  use SpendingWeb.AppCase, async: true
  alias SpendingWeb.Screens

  # What Users, banks and the world call things. All else that `Screens` makes up has "zqx" in it.
  @names [
           "Spending",
           "SimpleFIN",
           "dora",
           "ana",
           "ben",
           "cem",
           "Village Bank",
           "Checking",
           "Card"
         ] ++
           ["Joint", "Lamp", "Sent", "Gym", "Corner", "Climbing", "Bens", "Car Loan", "Euros"] ++
           ["Lunch", "Cems", "Bread", "Plants", "green", "food", "With Ben", "Tea", "Back"] ++
           ["receipt.png", "Duplicate", "Ruled Store", "Fund", "USD", "EUR"]

  @rows Enum.map_join(
          ~w(.rows .cards .limits .bars .rules .categories .coming-up),
          ", ",
          &"#{&1} li:has(a, button)"
        )

  @read ~w(aria-label aria-description title placeholder alt label)

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{app: app}
  end

  for size <- [:empty, :small] do
    @tag timeout: 600_000
    test "every text, date and amount is written for the User, with #{size} data", ctx do
      user = Screens.fill(ctx.app, unquote(size))
      paths = Screens.addresses(user, unquote(size))
      conn = put_req_header(user.conn, "accept-language", "en-XA")

      screens =
        for path <- paths,
            {:ok, view, html} = live(conn, path),
            html <- [html | opened(view)],
            do: {path, html}

      # Without one, a click is lost when the list changes under it.
      without_id =
        for {path, html} <- screens,
            row <- html |> LazyHTML.from_document() |> LazyHTML.query(@rows),
            LazyHTML.attribute(row, "id") == [],
            uniq: true,
            do: "#{path}: #{row |> LazyHTML.text() |> String.split() |> Enum.join(" ")}"

      assert without_id == [], "Rows without an id:\n" <> Enum.join(without_id, "\n")

      wrong =
        for {path, html} <- screens,
            text <- texts(html),
            what = wrong(text),
            uniq: true,
            do: "#{what}: #{inspect(text)} on #{path}"

      assert wrong == [], Enum.join(wrong, "\n")
    end
  end

  # What there is after each button that needs nothing else, one at a time
  defp opened(view) do
    for event <- ~w(more arrange sum select_all), has_element?(view, "[phx-click=#{event}]") do
      view |> element("[phx-click=#{event}]") |> render_click()
      render(view)
    end
  end

  defp texts(html) do
    page = LazyHTML.from_document(html)

    of_nodes =
      page
      |> LazyHTML.query("title, body")
      |> LazyHTML.to_tree()
      |> Enum.flat_map(&nodes/1)

    of_fields =
      for name <- @read,
          text <- page |> LazyHTML.query("[#{name}]") |> LazyHTML.attribute(name),
          do: text

    for text <- of_nodes ++ of_fields, text = String.trim(text), text != "", do: text
  end

  defp nodes({tag, _, _}) when tag in ~w(script style kbd), do: []
  # Time zones have names of their own, as currencies have codes.
  defp nodes({"option", _, [text]}) when is_binary(text),
    do: if(text =~ ~r"^([A-Z]{3}|UTC|\w+/[\w/+-]+)$", do: [], else: [text])

  defp nodes({"title", _, texts}),
    do: for("" <> text <- texts, do: String.replace(text, " · Spending", ""))

  defp nodes({_, _, inside}), do: Enum.flat_map(inside, &nodes/1)
  defp nodes("" <> text), do: [text]
  defp nodes(_), do: []

  defp wrong(text) do
    # Banks write in capitals. The longest first, as Ben is in Bens.
    names = Enum.sort_by(@names, &String.length/1, :desc)
    left = Enum.reduce(names, unmarked(text), &Regex.replace(~r/#{Regex.escape(&1)}/i, &2, ""))

    cond do
      Regex.replace(~r/\S*zqx\S*/i, left, "") =~ ~r/\p{L}/u -> "not from gettext"
      text =~ ~r/\d[.,]\d|\d{4}-\d\d/ -> "not from Spending.Locale"
      # A year may stand alone.
      text =~ ~r/(?<!\d)(?!(19|20)\d\d(?!\d))\d{4,}/ -> "not from Spending.Locale"
      true -> nil
    end
  end

  # Marked texts may be in each other.
  defp unmarked(text) do
    case Regex.replace(~r/⟦[^⟦⟧]*⟧/u, text, " ") do
      ^text -> text
      less -> unmarked(less)
    end
  end

  # The walk can't come by every state of a page, such as a rare error. This reads the code.
  test "no template has a text of its own" do
    templates =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          code = File.read!(path),
          template <- if(path =~ ".heex", do: [code], else: sigils(code)),
          do: {path, template}

    assert length(templates) > 100

    wrong =
      for {path, template} <- templates,
          text <- own_texts(template),
          text =~ ~r/\p{L}/u,
          uniq: true,
          do: "#{path}: #{inspect(text)}"

    assert wrong == [], Enum.join(wrong, "\n")
  end

  test "only Spending.Locale writes dates" do
    for path <- Path.wildcard("lib/**/*.ex"), path != "lib/spending/locale.ex" do
      refute File.read!(path) =~ "strftime", path
    end
  end

  defp sigils(code) do
    for [_, long, short] <-
          Regex.scan(~r/~H(?:"""\n(.*?)\n *"""|\|(.*?)\|)/s, code <> "|", capture: :all)
          |> Enum.map(&pad/1),
        do: long <> short
  end

  defp pad([all, long]), do: [all, long, ""]
  defp pad(three), do: three

  # Without scripts, comments and what is Elixir
  defp own_texts(template) do
    html =
      template
      |> String.replace(~r/<script.*?<\/script>|<style.*?<\/style>|<!--.*?-->|<%.*?%>/s, "")
      |> without_code("", 0)

    read = Enum.join(@read, "|")
    fields = for [_, text] <- Regex.scan(~r/\s(?:#{read})="([^"]*)"/, html), do: text

    fields ++
      (html
       |> String.replace(~r/<[^>]*>/s, "\n")
       |> String.split("\n")
       |> Enum.map(&String.trim/1))
  end

  defp without_code("", kept, _), do: kept
  defp without_code("{" <> rest, kept, deep), do: without_code(rest, kept, deep + 1)
  defp without_code("}" <> rest, kept, deep), do: without_code(rest, kept, deep - 1)

  defp without_code(<<char::utf8, rest::binary>>, kept, deep),
    do: without_code(rest, if(deep == 0, do: <<kept::binary, char::utf8>>, else: kept), deep)
end
