defmodule SpendingWeb.Notices do
  @moduledoc """
  `POST /ollinone/notices`: the Hub's signed Notices. A 2xx confirms one;
  anything else makes the Hub send it again.

  Anyone can send to this address, so in this order: size (413), signature over
  the exact body (401), JSON and `app` (400). A type Spending doesn't know is
  confirmed, so the Hub stops sending it.

  A `user.deleted` is confirmed once `Spending.UserDeletion` has erased them, files
  included, and answered with a 503 until then.
  """
  import Plug.Conn
  require Logger
  alias Spending.{Instance, UserDeletion}

  @max_bytes 64 * 1024

  def init(opts), do: opts

  def call(%{path_info: ["ollinone", "notices"], method: "POST"} = conn, _) do
    {conn, status} = receive_notice(conn)
    conn |> send_resp(status, "") |> halt()
  end

  def call(conn, _), do: conn

  defp receive_notice(conn) do
    config = Instance.current().config

    with {:ok, body, conn} <- read_body(conn, length: @max_bytes) do
      if signed_by_hub?(body, get_req_header(conn, "ollinone-signature"), config.notice_key),
        do: {conn, act(Jason.decode(body), config.client_id)},
        else: {conn, 401}
    else
      {:more, _, conn} -> {conn, 413}
      {:error, _} -> {conn, 400}
    end
  end

  defp signed_by_hub?(body, [signature], key) do
    with {:ok, <<signature::binary-size(64)>>} <- Base.decode64(signature),
         {:ok, <<key::binary-size(32)>>} <- Base.decode64(key) do
      :crypto.verify(:eddsa, :none, body, signature, [key, :ed25519])
    else
      _ -> false
    end
  end

  defp signed_by_hub?(_, _, _), do: false

  defp act({:ok, %{"app" => app, "type" => "user.deleted"} = notice}, app) do
    case notice do
      %{"subject" => "" <> _ = sub} when sub != "" -> erase(sub)
      _ -> 400
    end
  end

  defp act({:ok, %{"app" => app}}, app), do: 204
  defp act(_, _), do: 400

  defp erase(sub) do
    instance = Instance.current()

    if Instance.await_ready(instance, instance.config.starting_wait_ms) and
         UserDeletion.erase(sub) == :ok,
       do: 204,
       else: 503
  rescue
    # The database is away, or something had to wait too long. Its text may hold their data.
    error ->
      Logger.error("a deleted User isn't erased yet: #{inspect(error.__struct__)}")
      503
  end
end
