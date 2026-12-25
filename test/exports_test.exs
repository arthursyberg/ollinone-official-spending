defmodule Spending.ExportsTest do
  @moduledoc "Reports as CSV and PDF, and Transactions as CSV, with the amounts the pages have."
  use SpendingWeb.ReportsCase, async: true
  alias Spending.PDFText

  defp file(conn, path, fields \\ %{}) do
    conn = get(conn, address(path, fields))
    assert conn.status == 200
    assert ["attachment; filename=" <> _] = get_resp_header(conn, "content-disposition")
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    conn.resp_body
  end

  # Read as a spreadsheet does, splitting at `separator`
  defp csv(conn, path, fields \\ %{}, separator \\ ","),
    do: conn |> file(path, fields) |> parse(separator)

  defp parse("\uFEFF" <> text, separator) do
    for line <- String.split(text, "\r\n", trim: true), do: cells(line, separator, [])
  end

  defp cells(line, separator, cells) do
    {cell, rest} = cell(line, separator, "", false)
    if rest, do: cells(rest, separator, [cell | cells]), else: Enum.reverse([cell | cells])
  end

  defp cell("", _, cell, _), do: {cell, nil}
  defp cell("\"\"" <> rest, s, cell, true), do: cell(rest, s, cell <> "\"", true)
  defp cell("\"" <> rest, s, cell, true), do: cell(rest, s, cell, false)
  defp cell("\"" <> rest, s, "", false), do: cell(rest, s, "", true)

  defp cell(<<letter::utf8, rest::binary>>, s, cell, quoted) do
    if <<letter::utf8>> == s and not quoted,
      do: {cell, rest},
      else: cell(rest, s, cell <> <<letter::utf8>>, quoted)
  end

  defp sum(rows, column),
    do: rows |> Enum.map(&Decimal.new(Enum.at(&1, column))) |> Enum.reduce(&Decimal.add/2)

  test "Transactions as CSV are those on the page, and come to its total", ctx do
    path = add(ctx.conn, ctx.card, "Bazaar", "40", "2026-06-12", category: "Groceries")
    {:ok, view, _} = live(ctx.conn, path)
    gifts = option(view, "Gifts")

    render_submit(view, "save", %{
      "transaction" => %{
        "edit" => %{
          "note" => "Half for \"Mia\",\nhalf for us",
          "tags_text" => "party, market",
          "splits_sort" => ["0"],
          "splits" => %{"0" => %{"category_id" => gifts, "amount_text" => "15"}}
        }
      }
    })

    [header | rows] = csv(ctx.conn, "/transactions.csv")
    assert Enum.take(header, 6) == ["Date", "Name", "Amount", "Currency", "Category", "Account"]
    assert length(rows) == 12

    assert Enum.take(rows, 2) |> Enum.map(&Enum.take(&1, 8)) |> Enum.sort() == [
             ["2026-06-12", "Bazaar", "-15.00", "USD", "Gifts", "Card", "party, market"] ++
               ["Half for \"Mia\", half for us"],
             ["2026-06-12", "Bazaar", "-25.00", "USD", "Groceries", "Card", "party, market"] ++
               ["Half for \"Mia\", half for us"]
           ]

    for fields <- [
          %{"account" => Path.basename(ctx.card)},
          %{"category" => gifts},
          %{"from" => "2026-06-01", "way" => "out", "moved" => "no"},
          %{"text" => "corner"}
        ] do
      {:ok, page, _} = live(ctx.conn, address("/transactions", fields))
      [link] = page |> all("a[href^='/transactions.csv']") |> LazyHTML.attribute("href")
      [_ | rows] = ctx.conn |> file(link) |> parse(",")
      [total] = texts(page, "#sum .amount")

      total =
        total |> String.replace(["$", ",", "+"], "") |> String.replace("−", "-") |> Decimal.new()

      total = if fields["way"] == "out", do: Decimal.negate(total), else: total
      assert Decimal.equal?(sum(rows, 2), total), inspect(fields)
    end
  end

  test "a report as CSV has every figure of the page", ctx do
    fields = %{"period" => "month", "compare" => "before"}
    [header | rows] = csv(ctx.conn, "/reports.csv", fields)
    assert List.last(header) == "Net before"

    assert ["Everything", "", "2026-06-01", "2026-06-30", "USD", "2300.00", "425.25", "1874.75"] ++
             ["2000.00", "84.25", "1915.75"] == hd(rows)

    assert ["Without Transfers", "", _, _, "USD", "2000.00", "125.25", "1874.75" | _] =
             Enum.at(rows, 1)

    assert [
             "Month",
             "Jun 2026",
             "2026-06-01",
             "2026-06-30",
             "USD",
             "2300.00",
             "425.25",
             "1874.75"
           ] in rows

    view = report(ctx.conn, fields)

    for {by, panel} <- [{"Category", "by-category"}, {"Merchant", "by-merchant"}] do
      shown =
        for way <- ["out", "in"],
            {name, now, before} <- bars(view, panel, way),
            do: {name, now, before}

      exported = for [^by, name | cells] <- rows, do: {name, Enum.at(cells, 5), Enum.at(cells, 8)}
      plain = &(&1 |> String.replace(["$", ","], "") |> String.replace("−", "-"))

      assert Enum.sort(exported) ==
               Enum.sort(
                 for {name, now, before} <- shown, do: {name, plain.(now), plain.(before)}
               )
    end
  end

  test "a report as PDF has every figure of the page", ctx do
    fields = %{"period" => "last_12", "compare" => "before", "account" => Path.basename(ctx.card)}

    for fields <- [%{}, %{"period" => "month", "compare" => "before"}, fields] do
      pdf = ctx.conn |> file("/reports.pdf", fields) |> PDFText.read()
      view = report(ctx.conn, fields)

      for panel <- ["by-category", "by-merchant"],
          way <- ["out", "in"],
          bar <- bars(view, panel, way),
          text <- Tuple.to_list(bar),
          do: assert(pdf =~ text, "#{text} isn't in the PDF of #{inspect(fields)}")

      for amount <- texts(view, ".by-month .amount"), do: assert(pdf =~ amount, amount)
    end

    pdf = ctx.conn |> file("/reports.pdf", fields) |> PDFText.read()
    assert pdf =~ "Accounts: Card"
    assert pdf =~ "Jul 1, 2025 to Jun 30, 2026"
    assert pdf =~ "Compared with Jul 1, 2024 to Jun 30, 2025"

    assert ctx.conn |> file("/reports.pdf", %{"tag" => "x"}) |> PDFText.read() =~
             "There are no Transactions"
  end

  @formulas [
    "=HYPERLINK(\"http://evil.test\",\"Refund\")",
    "+1+1",
    "-2+3",
    "@SUM(A1)",
    "  =1+1",
    "＝1+1",
    "Shop;=1+1",
    "Shop\"; @SUM(A1)"
  ]

  test "no text becomes a formula in a spreadsheet, wherever it splits cells", ctx do
    for {name, n} <- Enum.with_index(@formulas, 1),
        do: add(ctx.conn, ctx.card, name, "1.#{n}", "2026-06-12")

    odd = add_account(ctx.conn, name: "=Account")
    path = add(ctx.conn, odd, "Plain", "7", "2026-06-12")
    {:ok, view, _} = live(ctx.conn, path)
    edit = %{note: "=note", tags_text: "=tag"}
    view |> form("#transaction", transaction: %{edit: edit}) |> render_submit()

    for path <- ["/transactions.csv", "/reports.csv"], separator <- [",", ";", "\t"] do
      cells = ctx.conn |> csv(path, %{}, separator) |> List.flatten()

      for cell <- cells, String.trim(cell) =~ ~r/^[=+\-@＝]/u do
        # Amounts are ours.
        assert cell =~ ~r/^-[\d.]+(,.*)?$/s, "#{path} has the formula #{cell}"
        refute cell =~ ~r/[=@+]/, "#{path} has the formula #{cell}"
      end
    end

    names = for [_, name | _] <- csv(ctx.conn, "/transactions.csv"), do: name
    assert ("'" <> hd(@formulas)) in names
    assert "Shop;'=1+1" in names
  end

  test "what a bank says is only ever text in a PDF", ctx do
    odd = [
      ") Tj ET /JS (app.alert(1))",
      "endstream endobj",
      "\\051 \\",
      "Łódź Café №",
      "日本 🍣",
      String.duplicate("W", 200)
    ]

    for name <- odd, do: add(ctx.conn, ctx.card, name, "3", "2026-06-12")
    pdf = file(ctx.conn, "/reports.pdf")
    text = PDFText.read(pdf)
    for name <- Enum.take(odd, 3) ++ ["Łódź Café"], do: assert(text =~ name)
    assert text =~ ~r/W{10,}…/
    refute pdf =~ "/JS"
    refute pdf =~ "app.alert"
    assert length(String.split(pdf, "%%EOF")) == 2
  end

  test "a PDF shows amounts and dates in letters it has, and pages say if it lacks some", ctx do
    in_language = &put_req_header(ctx.conn, "accept-language", &1)
    pdf = &(&1 |> in_language.() |> file("/reports.pdf") |> PDFText.read())
    # The narrow space between the thousands isn't in the fonts.
    assert pdf.("fr") =~ "4\u00A0000,00"
    assert pdf.("de") =~ "4.000,00"
    assert pdf.("ru") =~ "Jul 1, 2025"

    pages = ["/reports", "/year-in-review"]
    for path <- pages, do: refute(html_response(get(ctx.conn, path), 200) =~ "empty boxes")
    add(ctx.conn, ctx.card, "Пекарня", "3", "2026-06-12")

    for path <- pages,
        do: assert(html_response(get(ctx.conn, path), 200) =~ "shows empty boxes for others")
  end

  test "a shared Account is exported as its viewer sees it", ctx do
    ben = sign_in(ctx.app, "ben")
    share(ctx.conn, ctx.card, "ben")
    [_ | rows] = csv(ben, "/transactions.csv")
    assert length(rows) == 4
    assert Enum.uniq(for row <- rows, do: Enum.at(row, 5)) == ["Card (ana's)"]
    # What the bank called it, which its owner may have changed
    assert Enum.uniq(for row <- rows, do: Enum.at(row, 8)) == [""]
    assert [_] = csv(ben, "/reports.csv")
    fields = %{"account" => Path.basename(ctx.card)}
    assert length(csv(ben, "/reports.csv", fields)) > 5
    stop_sharing(ctx.conn, ctx.card)
    assert_error_sent(404, fn -> get(ben, address("/reports.pdf", fields)) end)
    assert [_] = csv(ben, "/transactions.csv")
  end
end
