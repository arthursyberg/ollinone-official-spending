defmodule SpendingWeb.AlertCase do
  @moduledoc """
  For tests of Alerts: `import SpendingWeb.AlertCase` next to another case. `alerts/1`
  reads `/alerts`, and `dismiss/2` and `choose/2` do there what a User does.
  """
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase, only: [once: 2]
  import SpendingWeb.PendingCase, only: [query: 2, text: 1]

  @doc "What the User is told, as `{kind, text}`, in order."
  def alerts(conn), do: conn |> once("/alerts") |> alerts_of()

  def alerts_of(view) do
    for li <- query(view, "#alerts li") do
      [kind] = LazyHTML.attribute(li, "data-kind")
      {kind, li |> LazyHTML.query("b") |> text()}
    end
  end

  @doc "Only the texts of one kind"
  def alerts(conn, kind), do: for({^kind, text} <- alerts(conn), do: text)

  @doc "Dismisses the only one of that kind."
  def dismiss(conn, kind) do
    conn
    |> once("/alerts")
    |> element("#alerts li[data-kind=#{kind}] button", "Dismiss")
    |> render_click()
  end

  @doc "Changes the settings. Fields are the form's, such as `on: [\"low\"]` or `amounts: %{low: %{\"USD\" => \"5\"}}`."
  def choose(conn, fields),
    do: conn |> once("/alerts") |> form("#alert-settings", alerts: fields) |> render_submit()
end
