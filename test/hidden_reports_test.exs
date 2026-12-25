defmodule Spending.HiddenReportsTest do
  @moduledoc "Nothing Hidden is in a report or a file of somebody else, whatever it is asked for."
  use SpendingWeb.HiddenCase, async: true
  alias Spending.PDFText

  @files ["/transactions.csv", "/reports.csv", "/reports.pdf"]
  @asked [
    "",
    "?period=month&compare=before",
    "?account=all&period=year&compare=year",
    "?period=days&from=2026-06-01&to=2026-06-30&merchant=ZQX+Ring+Shop",
    "?tag=secret",
    "?from=2026-06-01&to=2026-06-30&account=all"
  ]

  # What each file and page of a report says, whatever it is asked for
  defp files(conn, asked \\ @asked) do
    for path <- ["/reports" | @files], query <- asked, into: %{} do
      body = get(conn, path <> query).resp_body
      body = if path =~ "pdf", do: PDFText.read(body), else: body
      {path <> query, String.replace(body, ~r/ (data-phx-[a-z]+|id|content)="[^"]*"/, "")}
    end
  end

  test "it is in none of the files, by itself or in a sum", ctx do
    before = files(ctx.ben)
    ring(ctx)
    path = page(ctx.conn, "ZQX Ring Shop")
    assert files(ctx.ben) != before

    # Its User's files have it, also once it is Hidden.
    view = open(ctx.conn, path)

    view
    |> form("#edit", edit: %{hidden: "true", tags_text: "secret", note: "zqx note"})
    |> render_submit()

    for {path, text} <- files(ctx.conn, [""]),
        do: assert(text =~ "ZQX Ring Shop" and text =~ "90.00", path)

    assert files(ctx.ben) == before
    assert_no_trace(ctx.ben, ["zqx ring", "90.00", "secret", id(path)])
  end
end
