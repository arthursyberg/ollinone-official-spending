defmodule SpendingWeb.PolishCase do
  @moduledoc """
  Finds texts that skip `gettext`, and dates and amounts that skip `Spending.Locale`, by
  itself: `walk(ctx, :small)`. In the locale `en-XA` (`config/test.exs`) both put marks
  around what they write, so whatever has none on any screen, and isn't what the User
  wrote, went past them.
  """
  use ExUnit.CaseTemplate
  import ExUnit.Assertions
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import Plug.Conn, only: [put_req_header: 3]
  import SpendingWeb.AppCase, only: [start_spending: 0]
  alias Spending.TestClock
  alias SpendingWeb.Screens

  @endpoint SpendingWeb.Endpoint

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

  # `more` may be of the page and of a list in it.
  @opens ~w{[phx-click=more]:not([phx-target]) [phx-click=more][phx-target]} ++
           ~w([phx-click=arrange] [phx-click=sum] [phx-click=select_all])

  @read ~w(aria-label aria-description title placeholder alt label)
  @doc "The attributes that a User reads or hears."
  def read, do: @read

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.PolishCase
      setup :start
      @moduletag timeout: 600_000
    end
  end

  def start(_) do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    %{app: app}
  end

  def walk(ctx, size) do
    user = Screens.fill(ctx.app, size)
    paths = Screens.addresses(user, size)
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

  # What there is after each button that needs nothing else, one at a time
  defp opened(view) do
    for button <- @opens, has_element?(view, button) do
      view |> element(button) |> render_click()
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
end
