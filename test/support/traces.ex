defmodule SpendingWeb.Traces do
  @moduledoc """
  Looks for traces of a Hidden Transaction in all that a User it is Hidden from can
  reach. Every page load asks for what there is, so there are two ways to use it:

      before = everything(ben)
      # Something comes, and Ana hides it
      assert_same(before, everything(ben))

      assert_no_trace(ben, ["Ring Shop", "90.00", Path.basename(path)])

  The first finds what no word gives away, such as a count, a total or an order. The
  second also asks everything that has to be typed or sent. For open pages, `watch/1`
  them before, then `assert_told/2` or `assert_untold/1`.

  **For every new page, file or search**, whatever it is about:

    * A page or file without an id is opened by itself, and one with an id once a link
      leads there or `@with_id` says which ids it takes. A route that is none of these
      fails every test here, until it is in one of the lists below.
    * A file is read as it is, and a PDF as the text in it.
    * What appears only after something is typed or chosen goes in `asks/2`.
    * What pages are told while open is covered by `watch/1`. `assert_untold/1` also
      fails if one was told anything at all, even if it looks the same after.
    * A new way for a Transaction to show in something else, such as a budget, a bill or
      a receipt, needs its case in `test/hidden_links_test.exs`.
  """
  import ExUnit.Assertions
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase, only: [close: 1, once: 2, until: 1]

  @endpoint SpendingWeb.Endpoint

  # Pages for an id, by how the paths begin that have the ids
  @with_id %{
    "/accounts/" => :account,
    "/transactions/" => :transaction,
    "/bills/" => :transaction,
    "/budgets/" => :budget,
    "/receipts/" => :receipt
  }

  # These have only what the User added themself, and raise NotFound for all else.
  @own ~w(/connections/:id/disconnect /goals/:id /possessions/:id /rules/:id /categories/:id /categories/:id/delete)

  # Before anyone is signed in
  @not_ours ~w(/auth/callback)

  # Of links that differ only in what they ask for, such as the points of a chart
  @alike 4

  @doc """
  What the User sees at every address they can reach, and at some that they can't, by
  address. `also` are paths to try besides, such as that of the Hidden one.
  """
  def everything(conn, also \\ []) do
    fixed = for path <- routes(), not (path =~ ":"), do: path
    crawl(conn, fixed ++ also, %{})
  end

  defp routes do
    for %{verb: :get, path: path} <- SpendingWeb.Router.__routes__(),
        path not in @own and path not in @not_ours do
      if path =~ ":" and with_id(path) == nil,
        do: flunk("#{path} is new: say in SpendingWeb.Traces how to look at it")

      path
    end
  end

  defp with_id(path),
    do: Enum.find(Map.keys(@with_id), &String.starts_with?(path, &1 <> ":id"))

  defp crawl(_conn, [], seen), do: seen

  defp crawl(conn, paths, seen) do
    seen =
      paths
      |> Enum.uniq()
      |> Task.async_stream(&{&1, look(conn, &1)}, max_concurrency: 6, timeout: 60_000)
      |> Enum.into(seen, fn {:ok, look} -> look end)

    paths
    |> Enum.flat_map(&(follow(&1, seen[&1]) ++ siblings(&1)))
    |> Enum.uniq()
    |> Enum.reject(&is_map_key(seen, &1))
    |> then(&crawl(conn, &1, seen))
  end

  # Every page there is for the same id
  defp siblings(path) do
    with [_, start, id] <- Regex.run(~r"^(/[a-z]+/)([0-9a-f-]{36})", path),
         true <- is_map_key(@with_id, start) do
      for route <- routes(), with_id(route) == start, do: String.replace(route, ":id", id)
    else
      _ -> []
    end
  end

  # A month leads to the ones around it, which would go on forever.
  defp follow(from, html) do
    html
    |> LazyHTML.from_document()
    |> LazyHTML.query("[href]")
    |> LazyHTML.attribute("href")
    |> Enum.filter(&(&1 =~ ~r"^/(?!/)" and not (&1 =~ ~r"^/assets/")))
    |> Enum.reject(&(from =~ "month=" and &1 =~ "month="))
    |> Enum.uniq()
    |> Enum.group_by(&shape/1)
    |> Enum.flat_map(fn
      {{_, nil}, links} -> links
      {_, links} -> Enum.take(links, @alike)
    end)
  end

  defp shape(link) do
    %{path: path, query: query} = URI.parse(link)
    {path, query && query |> URI.decode_query() |> Map.drop(~w(from to month))}
  end

  # As it is before it is live, which is all of it and takes half the time. `watch/1`
  # looks at the rest.
  defp look(conn, path) do
    conn = get(conn, path)

    body =
      cond do
        live?(path) -> plain(conn.resp_body)
        # Its letters are numbers of glyphs, and packed.
        String.starts_with?(conn.resp_body, "%PDF") -> Spending.PDFText.read(conn.resp_body)
        true -> conn.resp_body
      end

    headers =
      for {k, v} <- conn.resp_headers, k not in ["x-request-id", "set-cookie"], do: "#{k}: #{v}\n"

    "#{conn.status}\n#{headers}\n#{body}"
  rescue
    error in [Spending.Access.NotFound, Spending.Access.Forbidden] -> inspect(error.__struct__)
  end

  defp live?(path) do
    route = Phoenix.Router.route_info(SpendingWeb.Router, "GET", URI.parse(path).path, "")
    is_map(route) and is_map_key(route, :phoenix_live_view)
  end

  # Without what differs at every load, and when an Account was updated.
  defp plain(html) do
    html
    |> String.replace(~r/ (data-phx-[a-z-]+|id)="(phx-)?[^"]*"/, fn found ->
      if found =~ ~r/^ (data-phx|id="phx-)/, do: "", else: found
    end)
    |> String.replace(~r/<meta name="csrf-token"[^>]*>/, "")
    |> String.replace(~r/Updated \w+ \d+, \d+ at \d+:\d+ [AP]M/, "Updated")
    |> String.replace(~r/>\s*</, ">\n<")
  end

  @doc "Both are from `everything/2`: nothing came, went or changed."
  def assert_same(before, now) do
    for {path, was} <- before, is = now[path], is != was do
      {was, is} = {String.split(was, "\n"), String.split(is || "no link leads here", "\n")}
      flunk("#{path} differs.\nIt had: #{inspect(was -- is)}\nIt has: #{inspect(is -- was)}")
    end

    assert Map.keys(now) -- Map.keys(before) == [], "links lead to new places"
    assert Map.keys(before) -- Map.keys(now) == [], "links no longer lead to places"
  end

  @doc """
  None of the `words` is anywhere the User can reach, and asking for one is as asking for
  what never was. Give what is only in the Hidden one: names, amounts, Categories, its id.
  """
  def assert_no_trace(conn, words, also \\ []) do
    seen = everything(conn, also)

    for {path, text} <- seen, word <- words do
      refute String.contains?(String.downcase(text), String.downcase(word)),
             "#{path} has a trace: #{word}"
    end

    pages = for {"/transactions/" <> _ = path, _} <- seen, live?(path), do: path

    # Nothing changes meanwhile, so what never was is asked for once and not for each word.
    never_for = &if &1 =~ ~r/^[\d.,]+$/, do: "98765.43", else: "qqzzqq"

    asked = asks(conn, pages, Enum.uniq(words ++ Enum.map(words, never_for)))

    for word <- words, never = never_for.(word) do
      assert length(asked[word]) == length(asked[never])

      for {{what, found}, {what, nothing}} <- Enum.zip(asked[word], asked[never]) do
        assert without(found, word) == without(nothing, never),
               "#{what} has a trace: #{word}"
      end
    end

    :ok
  end

  # What was asked for, as text and in the address of what was found
  defp without(answer, word),
    do: String.replace(answer, [word, URI.encode_www_form(word)], "")

  # Each thing that is only answered when asked, with the answer, by word
  defp asks(conn, pages, words) do
    links = links(conn, pages, words)
    Map.new(words, &{&1, asks(conn, &1) ++ links[&1]})
  end

  defp asks(conn, word) do
    rule = once(conn, "/rules/new")
    rule |> form("#rule", rule: %{text: word, new_name: "x"}) |> render_submit()
    rule = plain(render(rule))

    list = once(conn, "/transactions")
    # Which also offers every tag
    if has_element?(list, "#find"), do: search(list, word)

    files =
      for {path, fields} <- [
            {"/transactions.csv", %{text: word}},
            {"/reports.csv", %{merchant: word}},
            {"/reports.pdf", %{tag: word, compare: "before"}},
            {"/reports", %{merchant: word}}
          ],
          do: {path, look(conn, path <> "?" <> URI.encode_query(fields))}

    [
      {"the preview of a Rule", rule},
      {"the search of all Transactions", plain(render(list))}
      | files
    ]
  end

  # What can be linked to a Transaction. Each page is opened once, for all words.
  defp links(conn, pages, words) do
    found =
      for path <- pages, {:ok, view, _} <- [try_live(conn, path)] do
        found =
          for {form, field} <- [{"#refund", :refund}, {"#transfer", :transfer}],
              has_element?(view, form),
              word <- words do
            view |> form(form, [{field, %{search: word}}]) |> render_change()
            {word, {"the search #{form} on #{path}", plain(render(view))}}
          end

        close(view)
        found
      end

    found = found |> Enum.concat() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    Map.new(words, &{&1, found[&1] || []})
  end

  defp search(list, word) do
    list |> element("#find button", "More filters") |> render_click()
    list |> form("#search", filter: %{text: word}) |> render_change()
  end

  defp try_live(conn, path) do
    live(conn, path)
  rescue
    _ in [Spending.Access.NotFound, Spending.Access.Forbidden] -> :none
  end

  @doc """
  Opens every page the User can reach, to see what happens there while it is open. From
  then on, this process gets what each is told. With `paths`, only those: all pages of a
  User are told alike, so one is enough where only that matters.
  """
  def watch(conn, paths \\ nil) do
    # It ends when nothing holds it any more.
    session = :trace.session_create(:watch, self(), [])
    # What a page is told is an atom. The rest is its own clock, and LiveView's.
    :trace.recv(session, [{[:_, :_, :"$1"], [{:is_atom, :"$1"}], []}], [])

    paths = paths || conn |> everything() |> Map.keys()

    for path <- paths, live?(path), {:ok, view, _} <- [try_live(conn, path)] do
      # A page that loads again ends the view, and what stands in for its browser.
      Process.unlink(view.proxy |> elem(2))
      was = plain(render(view))
      :trace.process(session, view.pid, true, [:receive])
      {path, view, was, session}
    end
  end

  @doc "Whatever was open with one of the words no longer has it."
  def assert_told(watched, words) do
    shown =
      for {path, view, was, _} <- watched,
          Enum.any?(words, &String.contains?(was, &1)),
          do: {path, view}

    assert shown != [], "none of the open pages had it"
    until(fn -> Enum.all?(shown, fn {_, view} -> now(view) == :gone end) end)
    for {_, view, _, _} <- watched, do: close(view)
    :ok
  end

  @doc """
  Nothing reached any open page, not even that something may have changed: when that came
  would say something too. Only that Alerts were looked for is no trace, as the clock
  alone does that for each User.
  """
  def assert_untold(watched) do
    settle_updates()
    told = told()

    for {path, view, was, _} <- watched do
      assert now(view) == was, "#{path} changed while open"
      assert Map.get(told, view.pid, []) -- [:alerts_checked] == [], "#{path} was told"
    end

    :ok
  end

  defp told(told \\ %{}) do
    receive do
      {:trace, pid, :receive, what} ->
        told |> Map.update(pid, [what], &[what | &1]) |> told()
    after
      0 -> told
    end
  end

  @doc "Waits until every open page was told of what changed until now."
  def settle_updates do
    # A sync says that it is done just before it tells.
    Process.sleep(50)
    repo = Spending.Instance.current().repo

    for pid <-
          Registry.select(Spending.Registry, [
            {{{Spending.Updates, repo, :_}, :"$1", :_}, [], [:"$1"]}
          ]),
        do: until(fn -> not match?(%{waiting: true}, :sys.get_state(pid, 60_000)) end)
  end

  defp now(view) do
    # A page just being sent away gives where to instead.
    case Process.alive?(view.pid) && render(view) do
      "" <> html -> plain(html)
      _ -> :gone
    end
  catch
    :exit, _ -> :gone
  end
end
