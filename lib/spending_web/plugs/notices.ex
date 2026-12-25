defmodule SpendingWeb.Notices do
  @moduledoc """
  `POST /ollinone/notices`: the Hub's signed Notices. A 2xx confirms one;
  anything else makes the Hub send it again.

  Anyone can send to this address, so in this order: size (413), signature over
  the exact body (401), JSON and `app` (400). A type Spending doesn't know is
  confirmed, so the Hub stops sending it.
  """
  import Plug.Conn

  @max_bytes 64 * 1024

  def init(opts), do: opts

  def call(%{path_info: ["ollinone", "notices"], method: "POST"} = conn, _) do
    {conn, status} = receive_notice(conn)
    conn |> send_resp(status, "") |> halt()
  end

  def call(conn, _), do: conn

  defp receive_notice(conn) do
    config = Spending.Instance.current().config

    with {:ok, body, conn} <- read_body(conn, length: @max_bytes) do
      cond do
        not signed_by_hub?(body, get_req_header(conn, "ollinone-signature"), config.notice_key) ->
          {conn, 401}

        not for_this_app?(body, config.client_id) ->
          {conn, 400}

        true ->
          {conn, 204}
      end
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

  defp for_this_app?(body, app), do: match?({:ok, %{"app" => ^app}}, Jason.decode(body))
end
