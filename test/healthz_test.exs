defmodule Spending.HealthzTest do
  use SpendingWeb.AppCase, async: true

  setup do
    start_spending(hub: :unreachable, database: :unreachable)
    :ok
  end

  test "answers 200 while the Hub and the database are unreachable" do
    assert get(build_conn(), "/healthz").status == 200
  end

  test "reveals nothing" do
    conn = get(build_conn(), "/healthz")

    assert conn.resp_body == "ok"

    headers = for {name, _} <- conn.resp_headers, do: name
    assert Enum.sort(headers) == ["cache-control", "content-type"]
  end
end
