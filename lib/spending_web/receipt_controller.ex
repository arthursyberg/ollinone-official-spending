defmodule SpendingWeb.ReceiptController do
  @moduledoc """
  The file of a receipt, for whoever can see its Transaction. Anyone may have made it, so
  nothing in it may run as a page of ours: it goes out as the type that Spending found it to
  be, which the browser may not guess again, a PDF is only ever downloaded, and a photo
  opened by itself is in a sandbox that can load nothing.
  """
  use SpendingWeb, :controller
  require Logger
  alias Spending.{Access, Receipts, TimeZone}

  @types %{
    jpeg: {"image/jpeg", "jpg", "inline"},
    png: {"image/png", "png", "inline"},
    webp: {"image/webp", "webp", "inline"},
    pdf: {"application/pdf", "pdf", "attachment"}
  }

  def show(conn, %{"id" => id}) do
    user = conn.assigns.current_user
    receipt = Access.receipt!(user, id)
    {type, extension, disposition} = @types[receipt.type]
    day = receipt.inserted_at |> TimeZone.local(user) |> DateTime.to_date()
    path = Receipts.path(receipt)

    unless File.regular?(path) do
      Logger.error("the file of a receipt isn't there: #{receipt.id}")
      raise Access.NotFound
    end

    conn
    |> put_resp_content_type(type, nil)
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header(
      "content-security-policy",
      "default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'; sandbox"
    )
    |> put_resp_header("cross-origin-resource-policy", "same-origin")
    |> put_resp_header(
      "content-disposition",
      ~s(#{disposition}; filename="receipt-#{day}.#{extension}")
    )
    |> send_file(200, path)
  end
end
