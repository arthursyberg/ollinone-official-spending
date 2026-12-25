defmodule SpendingWeb.SignInController do
  @moduledoc "Where the Hub sends the browser back to. Sign-in starts in `SpendingWeb.Auth`."
  use SpendingWeb, :controller
  alias SpendingWeb.Auth

  def callback(conn, params) do
    {conn, pending} = Auth.take_sign_in(conn, params["state"])

    # Without a code, the Hub sent an error.
    with %{} <- pending,
         %{"code" => code} when is_binary(code) <- params,
         {:ok, tokens} <- Spending.Hub.finish_sign_in(code, pending) do
      conn |> Auth.put_signed_in(tokens) |> redirect(to: pending.return_to)
    else
      :unavailable -> Auth.hub_unavailable(conn)
      _ -> failed(conn)
    end
  end

  defp failed(conn) do
    conn
    |> put_status(400)
    |> put_view(html: SpendingWeb.SignInHTML)
    |> render(:failed, page_title: gettext("Sign-in didn't work"))
  end
end

defmodule SpendingWeb.SignInHTML do
  use SpendingWeb, :html

  def failed(assigns) do
    ~H"""
    <Layouts.message title={gettext("Sign-in didn't work")}>
      {gettext("It may have taken too long, or been started in another browser.")}
      <:action><.button href={~p"/"}>{gettext("Try again")}</.button></:action>
    </Layouts.message>
    """
  end

  def hub_unavailable(assigns) do
    ~H"""
    <Layouts.message title={gettext("Can't reach your Hub")}>
      {gettext("Spending signs you in through your Hub, which isn't answering. It may be starting.")}
      <:action><.button href={~p"/"}>{gettext("Try again")}</.button></:action>
    </Layouts.message>
    """
  end
end
