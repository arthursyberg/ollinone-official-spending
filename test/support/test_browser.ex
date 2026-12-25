defmodule Spending.TestBrowser do
  @moduledoc """
  One browser over time, without a real one: it keeps the cookies of Spending and
  of the stand-in Hub, and follows redirects between them.

      browser = app |> TestBrowser.new() |> TestBrowser.sign_in("ana")
      browser = TestBrowser.open(browser, "/")
      browser.at      # :spending, or :hub when it ended on a page of the Hub
      browser.status
      browser.body
      browser.path    # with its query

  `browser.conn` holds Spending's cookies: `live(browser.conn, "/")`.
  """
  import Phoenix.ConnTest
  alias Spending.StandInHub

  @endpoint SpendingWeb.Endpoint

  defstruct [:app, :conn, :hub_session, :at, :status, :body, :path]

  def new(app), do: %__MODULE__{app: app, conn: build_conn()}

  @doc "Loads a page of Spending, and follows where it leads."
  def open(browser, path) do
    conn = get(browser.conn, path)
    browser = %{browser | conn: recycle(conn)}

    if conn.status == 302,
      do: follow(browser, redirected_to(conn)),
      else: arrived(browser, :spending, conn.status, conn.resp_body, path)
  end

  @doc """
  Opens `path` and signs in at the Hub as `username`, adding that User to the Hub
  if it has none of that name. `follow: false` stops before the page itself loads.
  """
  def sign_in(browser, username, opts \\ []) do
    hub = browser.app.hub
    StandInHub.sub(hub, username) || StandInHub.add_user(hub, username)

    %{at: :hub, status: 200} = browser = open(browser, opts[:path] || "/")
    {browser, back} = post_hub(browser, browser.path, username)

    if opts[:follow] == false do
      conn = get(browser.conn, local(browser, back))
      302 = conn.status
      %{browser | conn: recycle(conn)}
    else
      follow(browser, back)
    end
  end

  @doc "Someone signs in at the Hub itself, not on the way to an App."
  def sign_in_at_hub(browser, username), do: browser |> post_hub("/sign-in", username) |> elem(0)

  defp follow(browser, url) do
    cond do
      path = local(browser, url) -> open(browser, path)
      String.starts_with?(url, browser.app.hub.public_origin) -> open_hub(browser, url)
    end
  end

  defp open_hub(browser, url) do
    response = Req.get!(url, [headers: hub_cookie(browser)] ++ options())

    case Req.Response.get_header(response, "location") do
      [location] ->
        follow(browser, url |> URI.merge(location) |> URI.to_string())

      [] ->
        path = String.replace_prefix(url, browser.app.hub.public_origin, "")
        arrived(browser, :hub, response.status, response.body, path)
    end
  end

  defp post_hub(browser, path, username) do
    response =
      Req.post!(browser.app.hub.public_origin <> path, [form: [username: username]] ++ options())

    [cookie] = Req.Response.get_header(response, "set-cookie")
    ["hub_session=" <> session | _] = String.split(cookie, ";")
    {%{browser | hub_session: session}, List.first(Req.Response.get_header(response, "location"))}
  end

  defp hub_cookie(%{hub_session: nil}), do: []
  defp hub_cookie(%{hub_session: session}), do: [cookie: "hub_session=" <> session]
  defp options, do: [redirect: false, retry: false]

  defp local(browser, url) do
    app_url = browser.app.url

    cond do
      String.starts_with?(url, "/") -> url
      String.starts_with?(url, app_url <> "/") -> String.replace_prefix(url, app_url, "")
      true -> nil
    end
  end

  defp arrived(browser, at, status, body, path),
    do: %{browser | at: at, status: status, body: body, path: path}
end
