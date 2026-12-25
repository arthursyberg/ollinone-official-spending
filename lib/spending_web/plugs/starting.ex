defmodule SpendingWeb.Starting do
  @moduledoc """
  The Hub calls Spending healthy before the migrations finish, so a page waits
  for them, then answers 503 and asks the browser to try again.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Plug.Conn
  alias Spending.Instance

  def init(opts), do: opts

  def call(conn, _) do
    instance = Instance.current()

    if Instance.await_ready(instance, instance.config.starting_wait_ms) do
      conn
    else
      conn
      |> put_resp_header("retry-after", "5")
      |> put_resp_content_type("text/plain")
      |> send_resp(503, gettext("Spending is starting. Try again in a moment."))
      |> halt()
    end
  end
end
