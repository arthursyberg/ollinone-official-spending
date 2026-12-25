defmodule SpendingWeb.ExportController do
  @moduledoc """
  Files to take elsewhere: the Transactions of a `SpendingWeb.Selection` as CSV, and a
  report (`SpendingWeb.ReportAddress`) as CSV or PDF. Each has the same address as the
  page it is of, and is a 404 where that asks for what the User can't see, or for nothing
  that makes sense.
  """
  use SpendingWeb, :controller
  alias Spending.{Access, Account, Accounts, Category, Money, Report, TimeZone, Transaction}
  alias SpendingWeb.{CSV, ReportAddress, ReportPDF, Selection}

  # A Transaction for several Categories has a row for each, so that the amounts in the
  # file add up to the total on the page.
  def transactions(conn, params) do
    user = conn.assigns.current_user
    changeset = Selection.change(params, Accounts.list(user))
    selection = Selection.read(user, changeset)
    if !changeset.valid?, do: raise(Access.NotFound)
    lots = Accounts.stream_transactions(user, selection)
    parents = Spending.Categories.parents()

    conn = conn |> file("transactions", "csv", "text/csv") |> send_chunked(200)

    header =
      CSV.row([
        gettext("Date"),
        gettext("Name"),
        gettext("Amount"),
        gettext("Currency"),
        gettext("Category"),
        gettext("Account"),
        gettext("Tags"),
        gettext("Note"),
        gettext("Bank's text"),
        gettext("Pending"),
        gettext("Moved between Accounts")
      ])

    Enum.reduce_while(
      Stream.concat([[CSV.start(), header]], rows(lots, selection, parents)),
      conn,
      fn
        rows, conn ->
          case chunk(conn, rows) do
            {:ok, conn} -> {:cont, conn}
            {:error, _} -> {:halt, conn}
          end
      end
    )
  end

  defp rows(lots, selection, parents) do
    Stream.map(lots, fn transactions ->
      for transaction <- transactions,
          part <- parts(transaction, selection[:categories], parents) do
        CSV.row([
          transaction.date,
          Transaction.name(transaction),
          {part.amount, transaction.account.currency},
          Money.name(transaction.account.currency),
          part.category && category_name(part.category, parents),
          Account.label(transaction.account),
          Enum.join(Transaction.tags(transaction), ", "),
          transaction.edit && transaction.edit.note,
          # Of somebody else's Account, it may say more than the name they gave it.
          if(transaction.account.shared_by == nil, do: transaction.description),
          if(transaction.pending, do: gettext("Yes")),
          if(transaction.transfer, do: gettext("Yes"))
        ])
      end
    end)
  end

  # Those that the selection is about, as in its total
  defp parts(transaction, nil, _), do: Transaction.parts(transaction)

  defp parts(transaction, ids, parents) do
    Enum.filter(
      Transaction.parts(transaction),
      &(&1.category_id in ids or (parents[&1.category_id] && parents[&1.category_id].id in ids))
    )
  end

  defp category_name(category, parents),
    do: Category.full_name(%{category | parent: parents[category.id]})

  def report_csv(conn, params) do
    {address, reports} = report(conn, params)
    compared = address.before != nil

    header =
      [
        gettext("By"),
        gettext("Name"),
        gettext("From"),
        gettext("To"),
        gettext("Currency"),
        gettext("In"),
        gettext("Out"),
        gettext("Net")
      ] ++
        if compared,
          do: [
            gettext("In before"),
            gettext("Out before"),
            gettext("Net before")
          ],
          else: []

    rows =
      for report <- reports,
          {by, row} <-
            [{gettext("Everything"), report.total}, {gettext("Without Transfers"), report.rest}] ++
              for(row <- report.months, do: {gettext("Month"), row}) ++
              for(row <- report.categories, do: {gettext("Category"), row}) ++
              for(row <- report.merchants, do: {gettext("Merchant"), row}) do
        CSV.row(
          [by, name(row), row.selection.period.first, row.selection.period.last] ++
            [Money.name(report.currency)] ++
            sums(row.now) ++ if(row.before, do: sums(row.before), else: [])
        )
      end

    conn
    |> file("report", "csv", "text/csv")
    |> send_resp(200, [CSV.start(), CSV.row(header), rows])
  end

  defp name(%{name: %Date.Range{} = month}), do: SpendingWeb.Components.month(month)
  defp name(%{name: "" <> name}), do: name
  defp name(%{category: %Category{} = category}), do: Category.name(category)
  defp name(%{selection: %{categories: _}}), do: gettext("No Category")
  defp name(_), do: nil

  defp sums(totals),
    do: for(sum <- [totals.in.all, totals.out.all, totals.net], do: {sum, totals.currency})

  def report_pdf(conn, params) do
    {address, reports} = report(conn, params)

    conn
    |> file("report", "pdf", "application/pdf")
    |> send_resp(200, ReportPDF.render(conn.assigns.current_user, address, reports))
  end

  defp report(conn, params) do
    user = conn.assigns.current_user
    changeset = params |> ReportAddress.address() |> ReportAddress.change()
    address = ReportAddress.read(user, changeset) || raise Access.NotFound
    {address, Report.list(user, address.selection, address.before)}
  end

  # Never opened as a page of ours, whatever is in it
  defp file(conn, name, extension, type) do
    today = Date.to_iso8601(TimeZone.today(conn.assigns.current_user))

    conn
    |> put_resp_content_type(type)
    |> put_resp_header(
      "content-disposition",
      ~s(attachment; filename="#{name}-#{today}.#{extension}")
    )
  end
end
