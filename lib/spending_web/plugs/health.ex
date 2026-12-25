defmodule SpendingWeb.Health do
  @moduledoc """
  `GET /healthz`: says only that Spending runs. Never touches the Hub, SimpleFIN
  or the database, and reveals nothing, since anyone can read it.
  """
  import Plug.Conn

  def init(opts), do: opts

  def call(%{path_info: ["healthz"], method: method} = conn, _) when method in ["GET", "HEAD"] do
    conn |> put_resp_content_type("text/plain") |> send_resp(200, "ok") |> halt()
  end

  def call(conn, _), do: conn
end
