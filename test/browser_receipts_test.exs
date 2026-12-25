defmodule Spending.BrowserReceiptsTest do
  @moduledoc "Adding, opening and taking away receipts in a real browser."
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.ReceiptCase, only: [png: 0, pdf: 0]

  @own ["ana", "Wallet", "Kettle", "Jun"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = SpendingWeb.AppCase.sign_in(app, "ana")
    path = add_transaction(ana, add_account(ana), description: "Kettle", amount: "40")
    folder = Path.join(System.tmp_dir!(), "receipts-#{Ecto.UUID.generate()}")
    File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf!(folder) end)

    file = fn name, content ->
      path = Path.join(folder, name)
      File.write!(path, content)
      path
    end

    page = conn |> browser_sign_in(app, "ana") |> visit(app.url <> path) |> assert_live()
    %{page: page, write: file, mode: if(ctx[:dark], do: "dark", else: "light")}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  @label "Add photos or PDFs, up to 10 MB each"

  defp walk(ctx) do
    ctx.page
    |> upload(@label, ctx.write.("kettle.png", png()))
    |> assert_has("#receipts li", text: "Photo", count: 1)
    |> upload(@label, ctx.write.("kettle.pdf", pdf()))
    |> assert_has("#receipts li", text: "PDF", count: 1)
    |> upload(@label, ctx.write.("fake.jpg", "<html>"))
    |> assert_has("#receipts [role=alert]", text: "isn't a photo or PDF")
    |> upload(@label, ctx.write.("big.png", :binary.copy("a", 10_000_001)))
    |> assert_has("#receipts [role=alert]", text: "too big")
    |> screen("receipts", ctx.mode)
    # Shown as a picture, though in a sandbox: its one pixel has loaded.
    |> evaluate(
      """
      (async () => {
        const link = [...document.querySelectorAll("#receipts li a")].find(a => a.textContent.includes("Photo"))
        const image = new Image()
        image.src = link.href
        await image.decode()
        return image.naturalWidth
      })()
      """,
      &assert(&1 == 1)
    )
    |> click("#receipts li:first-child button")
    |> assert_has("#receipts li", count: 1)
    |> refute_has("#receipts [role=alert]")
  end

  test("every screen is in the look, accessible and ready for translation", ctx, do: walk(ctx))

  @tag :dark
  test("and so in dark mode", ctx, do: walk(ctx))
end
