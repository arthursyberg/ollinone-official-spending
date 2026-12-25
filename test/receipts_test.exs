defmodule Spending.ReceiptsTest do
  @moduledoc "Adding photos and PDFs to a Transaction, and opening them."
  use SpendingWeb.AppCase, async: true
  import SpendingWeb.ReceiptCase

  setup do
    app = start_spending()
    conn = sign_in(app, "ana")
    account = add_account(conn)
    path = add_transaction(conn, account, description: "Kettle", amount: "40")
    %{app: app, conn: conn, account: account, path: path}
  end

  test "a photo and a PDF can be opened later", ctx do
    attach(ctx.conn, ctx.path, png())
    TestClock.advance(ctx.app.clock, minute: 1)
    assert attach(ctx.conn, ctx.path, pdf(), name: "kettle.pdf") =~ "PDF"
    assert contents(ctx.conn, ctx.path) == [png(), pdf()]
  end

  test "what a file is called says nothing about what it is", ctx do
    html = "<html><script>alert(1)</script></html>"
    svg = ~s(<svg xmlns="http://www.w3.org/2000/svg" onload="alert(1\)"/>)

    for content <- [html, svg, " ", "GIF89a" <> html, " " <> pdf()] do
      page = attach(ctx.conn, ctx.path, content, name: "photo.jpg")
      assert page =~ "isn&#39;t a photo or PDF"
    end

    assert attach(ctx.conn, ctx.path, html, name: "page.html") =~ "isn&#39;t a photo or PDF"
    assert files(ctx.app) == []

    attach(ctx.conn, ctx.path, png(), name: "bill.pdf")
    [receipt] = receipts(ctx.conn, ctx.path)
    assert ctx.conn |> get(receipt) |> get_resp_header("content-type") == ["image/png"]
  end

  test "each of the types is taken for what it is", ctx do
    for {start, type, shown} <- [
          {<<0xFF, 0xD8, 0xFF, 0xE0>>, "image/jpeg", "inline"},
          {"RIFF" <> <<4::little-32>> <> "WEBPVP8 ", "image/webp", "inline"},
          {png(), "image/png", "inline"},
          {pdf(), "application/pdf", "attachment"}
        ] do
      path = add_transaction(ctx.conn, ctx.account, description: type)
      attach(ctx.conn, path, start)
      [receipt] = receipts(ctx.conn, path)
      conn = get(ctx.conn, receipt)
      assert response(conn, 200) == start
      assert get_resp_header(conn, "content-type") == [type]
      assert [disposition] = get_resp_header(conn, "content-disposition")
      assert disposition =~ ~r/^#{shown}; filename="receipt-[\d-]+\.\w+"$/
    end
  end

  test "nothing in one can run on Spending's address", ctx do
    attach(ctx.conn, ctx.path, png("<script>alert(1)</script>"))
    [receipt] = receipts(ctx.conn, ctx.path)
    conn = get(ctx.conn, receipt)
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
    assert [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "default-src 'none'"
    assert policy =~ "sandbox"
    assert get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "one that is too big is refused, and one that just fits isn't", ctx do
    most = 10_000_000 - byte_size(png())
    assert attach(ctx.conn, ctx.path, png(:binary.copy("a", most + 1))) =~ "up to 10 MB."
    assert receipts(ctx.conn, ctx.path) == []
    assert attach(ctx.conn, ctx.path, png(:binary.copy("a", most))) =~ "10 MB, added"
  end

  describe "undo" do
    test "takes back that one was added, and its file goes", ctx do
      attach(ctx.conn, ctx.path, png())
      [receipt] = receipts(ctx.conn, ctx.path)
      undo(ctx.conn)
      assert receipts(ctx.conn, ctx.path) == []
      assert_error_sent(404, fn -> get(ctx.conn, receipt) end)
      assert files(ctx.app) == []
    end

    test "takes back that one was taken away, until something else is changed", ctx do
      attach(ctx.conn, ctx.path, png("a"))
      TestClock.advance(ctx.app.clock, minute: 1)
      attach(ctx.conn, ctx.path, png("b"))
      [first, _] = receipts(ctx.conn, ctx.path)
      take_away(ctx.conn, ctx.path)
      assert contents(ctx.conn, ctx.path) == [png("b")]
      assert_error_sent(404, fn -> get(ctx.conn, first) end)
      undo(ctx.conn)
      assert contents(ctx.conn, ctx.path) == [png("a"), png("b")]

      take_away(ctx.conn, ctx.path)
      assert length(files(ctx.app)) == 2
      take_away(ctx.conn, ctx.path)
      assert files(ctx.app) == [png("b")]
      undo(ctx.conn)
      assert contents(ctx.conn, ctx.path) == [png("b")]
    end
  end

  describe "others" do
    setup ctx do
      attach(ctx.conn, ctx.path, png())
      [receipt] = receipts(ctx.conn, ctx.path)
      Map.merge(ctx, %{ben: sign_in(ctx.app, "ben"), receipt: receipt})
    end

    test "can't open one in a Private Account, nor know that it is there", ctx do
      assert_error_sent(404, fn -> get(ctx.ben, ctx.receipt) end)
      assert_error_sent(404, fn -> get(ctx.ben, "/receipts/#{Ecto.UUID.generate()}") end)
      assert_error_sent(404, fn -> get(ctx.ben, "/receipts/..%2Fa") end)
    end

    test "can open one in an Account that is shared with them, and change nothing", ctx do
      share(ctx.conn, ctx.account, "ben")
      assert contents(ctx.ben, ctx.path) == [png()]
      {:ok, view, _} = live(ctx.ben, ctx.path)
      refute has_element?(view, "#receipts button")
      refute has_element?(view, "input[type=file]")
      stop_sharing(ctx.conn, ctx.account)
      assert_error_sent(404, fn -> get(ctx.ben, ctx.receipt) end)
    end

    test "can't open one of a Hidden Transaction", ctx do
      share(ctx.conn, ctx.account, "ben")
      {:ok, view, _} = live(ctx.conn, ctx.path)
      view |> form("#transaction", transaction: %{edit: %{hidden: "true"}}) |> render_submit()
      assert contents(ctx.conn, ctx.path) == [png()]
      assert_error_sent(404, fn -> get(ctx.ben, ctx.receipt) end)
    end
  end
end
