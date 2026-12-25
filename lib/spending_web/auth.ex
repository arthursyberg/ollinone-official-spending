defmodule SpendingWeb.Auth do
  @moduledoc """
  Who is signed in. The page gets them as `@current_user`.

  Spending follows whoever is signed in to the Hub in this browser and has no
  sign-out of its own. The Hub doesn't say when someone signs out of it or
  another User signs in, so every page load asks it again (`follow_hub/2`). A
  browser signed in to the Hub comes straight back: the same User keeps their
  session, another User's replaces it. With the Hub unreachable, a live session
  carries on.

  A page already open keeps working until its access token runs out, then
  renews the session (`on_mount/4`), and closes if the Hub refuses the User. It
  loads again as soon as something is no longer shared with them.

  It is also kept current (`Spending.Updates`): a page with a `refresh(socket)` gets that
  called after something changed that its User can see. It loads what is shown again, and
  leaves alone what they do there: what they typed, selected and opened, and what was said
  to them. A page that is a form to fill in has none.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Phoenix.Controller, only: [redirect: 2, put_view: 2, render: 3]
  import Plug.Conn
  require Phoenix.LiveView
  alias Phoenix.LiveView
  alias Spending.{Access, Clock, Hub, Instance, Locale, Repo, Sessions, Sharing, Updates, User}

  # Set by a sign-in that just came back, so that the next page load needn't ask again.
  @checked_cookie "_spending_hub_checked"
  @checked_opts [max_age: 60, http_only: true, secure: true, same_site: "Lax"]

  # One for each sign-in under way, as several tabs may load at once.
  @sign_in_cookie "_spending_sign_in_"
  @sign_in_s 10 * 60
  @sign_in_opts [
    encrypt: true,
    max_age: @sign_in_s,
    path: "/auth",
    http_only: true,
    secure: true,
    same_site: "Lax"
  ]
  # Longer ones don't fit in a cookie, and lose their query.
  @max_return_to 2_000

  defmodule SignInRequired do
    @moduledoc "A live page connects without a session. A 4xx makes the browser load the page again."
    defexception message: "sign-in required", plug_status: 401
  end

  defmodule HubUnavailable do
    @moduledoc "A live page can't connect for now. The browser keeps trying."
    defexception message: "the Hub can't be reached", plug_status: 503
  end

  # Plugs

  @doc "Writes amounts and dates as the browser's language does (`Spending.Locale`), on live pages too."
  def put_locale(conn, _opts) do
    locale = conn |> get_req_header("accept-language") |> List.first() |> Locale.read()
    Locale.put(locale)

    if get_session(conn, :locale) == locale,
      do: conn,
      else: put_session(conn, :locale, locale)
  end

  @doc "For pages: asks the Hub who this is, unless it just said so."
  def follow_hub(conn, _opts) do
    conn = fetch_cookies(conn)

    if conn.cookies[@checked_cookie] do
      conn |> delete_resp_cookie(@checked_cookie, @checked_opts) |> require_session([])
    else
      with :unavailable <- start_sign_in(conn) do
        case Sessions.current_user(get_session(conn, :token)) do
          {:ok, user, _} -> signed_in(conn, user)
          _ -> hub_unavailable(conn)
        end
      end
    end
  end

  @doc "For plain routes: needs a session, renewed first if its access token has run out."
  def require_session(conn, _opts) do
    case Sessions.current_user(get_session(conn, :token)) do
      {:ok, user, _} ->
        signed_in(conn, user)

      :unavailable ->
        hub_unavailable(conn)

      :sign_in_required when conn.method == "GET" ->
        with :unavailable <- start_sign_in(conn), do: hub_unavailable(conn)

      :sign_in_required ->
        conn |> send_resp(401, gettext("Sign-in required")) |> halt()
    end
  end

  # Nobody else may see the page later, from the browser's cache.
  defp signed_in(conn, user),
    do: conn |> put_resp_header("cache-control", "no-store") |> assign(:current_user, user)

  defp start_sign_in(conn) do
    with {:ok, url, pending} <- Hub.start_sign_in() do
      pending = Map.merge(pending, %{return_to: return_to(conn), at: Clock.now()})

      conn
      |> put_resp_cookie(sign_in_cookie(pending.state), pending, @sign_in_opts)
      |> put_resp_header("cache-control", "no-store")
      |> redirect(external: url)
      |> halt()
    end
  end

  # Built from the parts, so that it always is a path of ours.
  defp return_to(conn) do
    path = "/" <> Enum.join(conn.path_info, "/")
    full = if conn.query_string == "", do: path, else: path <> "?" <> conn.query_string
    if byte_size(full) > @max_return_to, do: path, else: full
  end

  # The sign-in callback

  @doc "Takes the sign-in this browser started, which must come back to it within 10 minutes."
  def take_sign_in(conn, state) when is_binary(state) do
    name = sign_in_cookie(state)
    conn = fetch_cookies(conn, encrypted: [name])
    pending = conn.cookies[name]
    conn = delete_resp_cookie(conn, name, @sign_in_opts)

    with %{state: ^state, at: at} <- pending,
         true <- DateTime.diff(Clock.now(), at) < @sign_in_s do
      {conn, pending}
    else
      _ -> {conn, nil}
    end
  end

  def take_sign_in(conn, _state), do: {conn, nil}

  @doc "Gives the browser the session of whoever the Hub says it is."
  def put_signed_in(conn, tokens) do
    conn =
      case Sessions.sign_in(get_session(conn, :token), tokens) do
        {:kept, token} ->
          put_session(conn, :token, token)

        {:new, token} ->
          Plug.CSRFProtection.delete_csrf_token()

          conn
          |> clear_session()
          |> put_session(:token, token)
          |> put_session(:locale, Locale.current())
      end

    put_resp_cookie(conn, @checked_cookie, "1", @checked_opts)
  end

  @doc "Says that the Hub can't be reached."
  def hub_unavailable(conn) do
    conn
    |> put_status(503)
    |> put_resp_header("retry-after", "5")
    |> put_resp_header("cache-control", "no-store")
    |> put_view(html: SpendingWeb.SignInHTML)
    |> render(:hub_unavailable, page_title: gettext("Can't reach your Hub"))
    |> halt()
  end

  defp sign_in_cookie(state),
    do: @sign_in_cookie <> Base.url_encode64(:crypto.hash(:md5, state), padding: false)

  # Live pages

  def on_mount(:signed_in, _params, session, socket) do
    token = session["token"]
    Locale.put(session["locale"] || "en")

    case Sessions.current_user(token) do
      {:ok, user, expires_at} ->
        socket = Phoenix.Component.assign(socket, :current_user, user)

        if LiveView.connected?(socket) do
          check_later()
          # Before the page reads anything, so that it can't miss one.
          Sharing.subscribe(user)
          if refreshes?(socket), do: Updates.subscribe(user)
        end

        {:cont, keep_checking(socket, token, expires_at)}

      :sign_in_required ->
        raise SignInRequired

      :unavailable ->
        raise HubUnavailable
    end
  end

  defp keep_checking(socket, token, expires_at) do
    socket
    |> LiveView.put_private(:auth, %{expires_at: expires_at, path: "/"})
    |> LiveView.attach_hook(:auth_path, :handle_params, fn _params, url, socket ->
      uri = URI.parse(url)
      path = if uri.query, do: uri.path <> "?" <> uri.query, else: uri.path
      {:cont, update_auth(socket, path: path)}
    end)
    |> LiveView.attach_hook(:auth_check, :handle_info, fn
      {__MODULE__, :check}, socket -> {:halt, check(socket, token)}
      # They can see less now. What is open may show it, so it loads again.
      :access_lost, socket -> {:halt, LiveView.redirect(socket, to: socket.private.auth.path)}
      :updated, socket -> {:halt, updated(socket)}
      _, socket -> {:cont, socket}
    end)
    |> LiveView.attach_hook(:auth_renewed, :handle_async, fn
      {__MODULE__, :renew}, result, socket -> {:halt, renewed(socket, result)}
      _, _, socket -> {:cont, socket}
    end)
  end

  defp refreshes?(socket), do: function_exported?(socket.view, :refresh, 1)

  # Once, if several came while the page was busy.
  defp updated(socket) do
    receive do
      :updated -> updated(socket)
    after
      0 ->
        user = socket.assigns.current_user
        # Their time zone may be another one now.
        user = Repo.get(User, user.id) || user
        socket |> Phoenix.Component.assign(:current_user, user) |> socket.view.refresh()
    end
  rescue
    # What the page is about is gone, which loading it again says.
    Access.NotFound -> LiveView.redirect(socket, to: socket.private.auth.path)
  end

  defp check(socket, token) do
    if DateTime.after?(socket.private.auth.expires_at, Clock.now()) do
      check_later()
      socket
    else
      # Not here, as the Hub may take its time.
      LiveView.start_async(socket, {__MODULE__, :renew}, fn -> Sessions.current_user(token) end)
    end
  end

  # Loading the page again sends the browser to the Hub, which says why.
  defp renewed(socket, {:ok, :sign_in_required}),
    do: LiveView.redirect(socket, to: socket.private.auth.path)

  defp renewed(socket, result) do
    check_later()

    case result do
      {:ok, {:ok, _user, expires_at}} -> update_auth(socket, expires_at: expires_at)
      _ -> socket
    end
  end

  defp update_auth(socket, changes),
    do: LiveView.put_private(socket, :auth, Map.merge(socket.private.auth, Map.new(changes)))

  defp check_later do
    Process.send_after(self(), {__MODULE__, :check}, Instance.current().config.session_check_ms)
  end
end
