defmodule SpendingWeb.ReceiptCase do
  @moduledoc """
  Receipts as a User adds and opens them: `import SpendingWeb.ReceiptCase`. `path` is that
  of a Transaction's page. `files/1` is what the App's file storage holds.
  """
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase, only: [read_page: 2]

  @endpoint SpendingWeb.Endpoint

  @doc "A PNG of one pixel. Another `mark` makes another file."
  def png(mark \\ "") do
    Base.decode64!(
      "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="
    ) <> mark
  end

  def pdf(mark \\ ""), do: "%PDF-1.4\n#{mark}\n%%EOF\n"

  @doc "Chooses a file there and returns the page, which says what came of it."
  def attach(conn, path, content, fields \\ []) do
    {:ok, view, _} = live(conn, path)
    name = fields[:name] || "receipt.png"
    file = %{name: name, content: content, type: fields[:type] || MIME.from_path(name)}
    input = file_input(view, "#receipts form", :receipt, [file])

    # As a browser does, which sends only what isn't refused when it is chosen.
    unless view |> form("#receipts form") |> render_change(input) =~ ~s(role="alert"),
      do: render_upload(input, name)

    render(view)
  end

  @doc "The addresses of those on the page."
  def receipts(conn, path) do
    conn
    |> read_page(path)
    |> LazyHTML.from_document()
    |> LazyHTML.query("#receipts li a")
    |> LazyHTML.attribute("href")
  end

  @doc "What is in each of them."
  def contents(conn, path),
    do: for(receipt <- receipts(conn, path), do: conn |> get(receipt) |> response(200))

  def take_away(conn, path, n \\ 1) do
    {:ok, view, _} = live(conn, path)
    view |> element("#receipts li:nth-child(#{n}) button") |> render_click()
  end

  def undo(conn) do
    {:ok, view, _} = live(conn, "/transactions")
    view |> element("#undo") |> render_click()
  end

  # One may be deleted between being listed and being read.
  def files(app) do
    with {:ok, names} <- File.ls(app.receipts) do
      for name <- Enum.sort(names),
          {:ok, content} <- [File.read(Path.join(app.receipts, name))],
          do: content
    else
      {:error, :enoent} -> []
    end
  end
end
