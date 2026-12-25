defmodule SpendingWeb.PendingCase do
  @moduledoc """
  For tests of Pending purchases and duplicates: `use SpendingWeb.PendingCase, async: true`,
  on the setup of `SpendingWeb.SyncCase`. After every sync here, what is shown must come
  to what the bank says, and syncing again must change nothing: `sync/1` checks both.
  `unsure/2` is for when the User has to say first.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  import SpendingWeb.SyncCase
  alias Spending.{StandInSimpleFIN, TestClock}

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.SyncCase, async: true
      import SpendingWeb.PendingCase
    end
  end

  def open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  def query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  def text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  def amounts(conn), do: for(row <- rows(conn), do: row.amount)

  def rows(conn, path \\ "/transactions") do
    for row <- conn |> open(path) |> query("#transactions li") do
      %{
        name: row |> LazyHTML.query("a b:first-child") |> Enum.at(0) |> text(),
        amount: row |> LazyHTML.query(".amount") |> text() |> String.replace("−", "-"),
        pending: text(row) =~ "Pending",
        category: row |> LazyHTML.query(".category") |> text(),
        tags: for(tag <- LazyHTML.query(row, ".tag"), do: text(tag)),
        path: row |> LazyHTML.query("a") |> LazyHTML.attribute("href") |> hd()
      }
    end
  end

  def total(conn) do
    for amount <- amounts(conn), reduce: Decimal.new(0) do
      sum -> amount |> String.replace(["$", ",", "+"], "") |> Decimal.new() |> Decimal.add(sum)
    end
  end

  def page(conn, name), do: Enum.find(rows(conn), &(&1.name == name)).path

  # The possible duplicates that are asked about, each with what it may be.
  def questions(conn, path \\ "/review") do
    for question <- conn |> open(path) |> query(".duplicate"),
        do: question |> LazyHTML.query("li") |> Enum.count()
  end

  def again(ctx) do
    sync_now(ctx)
    once = {rows(ctx.conn), questions(ctx.conn)}
    sync_now(ctx)
    assert {rows(ctx.conn), questions(ctx.conn)} == once
  end

  def assert_total(ctx) do
    bank = StandInSimpleFIN.total(ctx.simplefin, ctx.account)
    assert Decimal.equal?(total(ctx.conn), bank), "#{total(ctx.conn)} shown, #{bank} at the bank"
  end

  def sync(ctx) do
    sync_now(ctx)
    assert_total(ctx)
    again(ctx)
    assert_total(ctx)
    assert questions(ctx.conn) == []
  end

  def unsure(ctx, questions) do
    sync_now(ctx)
    assert Enum.sort(questions(ctx.conn)) == questions
    again(ctx)
    assert Enum.sort(questions(ctx.conn)) == questions
  end

  def hold(ctx, description, amount, fields \\ []),
    do: buy(ctx, description, [amount: amount, pending: true] ++ fields)

  def settle_as(ctx, id, fields \\ []),
    do: StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, id, fields)

  def remove(ctx, id), do: StandInSimpleFIN.remove_transaction(ctx.simplefin, ctx.account, id)
  def days(ctx, n), do: TestClock.advance(ctx.app.clock, day: n)

  # The next answer lacks these, and maybe says so.
  def leaving_out(ctx, ids, error \\ nil) do
    StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, fn set ->
      accounts =
        for a <- set.accounts,
            do: %{a | transactions: Enum.reject(a.transactions, &(&1.id in ids))}

      errors =
        if error, do: [%{code: "act.failed", msg: error, account_id: ctx.account}], else: []

      %{set | accounts: accounts, errlist: errors}
    end)
  end

  # All that a User can do to one today
  def work_on(ctx, path) do
    view = open(ctx.conn, path)

    fields = %{
      name: "Lunch",
      tags_text: "holiday, ben",
      note: "With Ben",
      category_id: option(view, "Gifts")
    }

    view |> form("#edit", edit: fields) |> render_submit()
  end

  def assert_work(ctx, amount) do
    assert [%{name: "Lunch", category: "Gifts", tags: ["holiday", "ben"]} = row] =
             Enum.filter(rows(ctx.conn), &(&1.name == "Lunch"))

    assert row.amount == amount
    assert ctx.conn |> open(row.path) |> element("textarea") |> render() =~ "With Ben"
    row
  end

  def say(ctx, path \\ "/review", button, n \\ 0) do
    view = open(ctx.conn, path)
    selector = if button == :same, do: "[phx-click=same]", else: "[phx-click=separate]"
    [event | _] = view |> query(selector) |> Enum.drop(n)
    [gone] = LazyHTML.attribute(event, "phx-value-gone")
    came = event |> LazyHTML.attribute("phx-value-came") |> List.first()
    came = if came, do: "[phx-value-came='#{came}']", else: ""
    view |> element("#{selector}[phx-value-gone='#{gone}']#{came}") |> render_click()
  end
end
