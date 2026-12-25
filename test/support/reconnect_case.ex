defmodule SpendingWeb.ReconnectCase do
  @moduledoc """
  For tests of Accounts that go and come back: `use SpendingWeb.ReconnectCase, async: true`,
  on the setup of `SpendingWeb.SyncCase`.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase, only: [once: 2]
  import SpendingWeb.SyncCase
  alias Spending.{StandInSimpleFIN, TestClock}

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.SyncCase, async: true
      import SpendingWeb.ReconnectCase
    end
  end

  def open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  def query(html, selector), do: html |> LazyHTML.from_document() |> LazyHTML.query(selector)
  def text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  # Name and path of each
  def accounts(conn, path \\ "/") do
    for card <- conn |> once(path) |> render() |> query("#accounts a"),
        do: {card |> LazyHTML.query(".name") |> text(), hd(LazyHTML.attribute(card, "href"))}
  end

  def transactions(conn) do
    for row <- conn |> once("/transactions") |> render() |> query("#transactions li"),
        do: {row |> LazyHTML.query("a b:first-child") |> Enum.at(0) |> text(), row_amount(row)}
  end

  def row_amount(row),
    do: row |> LazyHTML.query(".amount") |> text() |> String.replace(["−", "$"], "")

  def transaction(conn, name) do
    conn |> once("/transactions") |> element("#transactions a", name) |> render() |> href()
  end

  def href(html), do: html |> query("a") |> LazyHTML.attribute("href") |> hd()

  def disconnect(ctx) do
    view = once(ctx.conn, "/connections")

    path =
      view |> render() |> query("a.delete") |> LazyHTML.attribute("href") |> hd()

    ctx.conn |> once(path) |> element("button", "Disconnect") |> render_click()
    TestClock.advance(ctx.app.clock, minute: 1)
  end

  def erase(ctx, path),
    do: ctx.conn |> once(path <> "/delete") |> element("button", "Delete") |> render_click()

  def ago(ctx, days),
    do: ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-days)

  def history(ctx) do
    for {name, amount, days} <- [
          {"Corner Market", "-30.25", 3},
          {"Coffee", "-4", 9},
          {"Coffee", "-4", 9},
          {"Paycheck", "2000", 60},
          {"Bookshop", "-12", 130}
        ],
        do: buy(ctx, name, amount: amount, on: ago(ctx, days))
  end

  def renew(ctx, fields \\ [])
  def renew(ctx, ids: :none), do: ctx

  def renew(ctx, fields) do
    %{ctx | account: StandInSimpleFIN.renew_ids(ctx.simplefin, ctx.account, fields)}
  end

  # Connected again, and after two more syncs, all is as it was.
  def assert_same(ctx, accounts, transactions) do
    for _ <- 1..3 do
      assert accounts(ctx.conn) == accounts
      assert Enum.sort(transactions(ctx.conn)) == Enum.sort(transactions)
      assert accounts(ctx.conn, "/review") == []
      refute shown(ctx.conn, "/review") =~ "Possible duplicates"
      sync_now(ctx)
    end

    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  def href_of(found), do: found |> LazyHTML.attribute("href") |> hd()
end
