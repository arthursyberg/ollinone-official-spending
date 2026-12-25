defmodule Spending.HarnessTest do
  @moduledoc "What every other test relies on: each has a Spending of its own."
  use SpendingWeb.AppCase, async: true

  defmodule WhereAmI do
    use Phoenix.LiveView

    def render(assigns), do: ~H"<p>{@here}</p>"

    def mount(_, _, socket) do
      {:ok, socket |> assign(here: "") |> start_async(:here, &here/0)}
    end

    def handle_async(:here, {:ok, here}, socket), do: {:noreply, assign(socket, here: here)}

    def here do
      %{rows: [[database]]} = Spending.Repo.query!("SELECT current_database()")
      "#{database} at #{Spending.Clock.now()}"
    end
  end

  defp here(app),
    do: "#{URI.parse(app.database).path |> String.trim("/")} at #{TestClock.now(app.clock)}"

  test "a page, and what it starts, use the test's own database and clock" do
    a = start_spending()
    b = start_spending()
    TestClock.advance(b.clock, day: 1)

    for app <- [a, b] do
      use_app(app)
      {:ok, view, _} = live_isolated(build_conn(), WhereAmI)
      assert render_async(view) =~ "<p>#{here(app)}</p>"
    end

    assert here(a) != here(b)
  end

  test "an app can be served over HTTPS at an address of its own" do
    app = start_spending(serve: true)

    response =
      Req.get!("https://127.0.0.1:#{URI.parse(app.url).port}/healthz",
        connect_options: [transport_opts: [verify: :verify_none]]
      )

    assert response.status == 200
  end
end
