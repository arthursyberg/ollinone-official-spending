defmodule Spending.ReconnectTest do
  @moduledoc "Disconnecting SimpleFIN, connecting again in the same Accounts, and deleting an Account."
  use SpendingWeb.SyncCase, async: true

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(html, selector), do: html |> LazyHTML.from_document() |> LazyHTML.query(selector)
  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  # Name and path of each
  defp accounts(conn, path \\ "/") do
    for card <- conn |> open(path) |> render() |> query("#accounts a"),
        do: {card |> LazyHTML.query(".name") |> text(), hd(LazyHTML.attribute(card, "href"))}
  end

  defp transactions(conn) do
    for row <- conn |> open("/transactions") |> render() |> query("#transactions li"),
        do: {row |> LazyHTML.query("a b:first-child") |> Enum.at(0) |> text(), row_amount(row)}
  end

  defp row_amount(row),
    do: row |> LazyHTML.query(".amount") |> text() |> String.replace(["−", "$"], "")

  defp transaction(conn, name) do
    conn |> open("/transactions") |> element("#transactions a", name) |> render() |> href()
  end

  defp href(html), do: html |> query("a") |> LazyHTML.attribute("href") |> hd()

  defp disconnect(ctx) do
    view = open(ctx.conn, "/connections")

    path =
      view |> render() |> query("a.delete") |> LazyHTML.attribute("href") |> hd()

    ctx.conn |> open(path) |> element("button", "Disconnect") |> render_click()
    TestClock.advance(ctx.app.clock, minute: 1)
  end

  defp erase(ctx, path),
    do: ctx.conn |> open(path <> "/delete") |> element("button", "Delete") |> render_click()

  defp ago(ctx, days),
    do: ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-days)

  defp history(ctx) do
    for {name, amount, days} <- [
          {"Corner Market", "-30.25", 3},
          {"Coffee", "-4", 9},
          {"Coffee", "-4", 9},
          {"Paycheck", "2000", 60},
          {"Bookshop", "-12", 130}
        ],
        do: buy(ctx, name, amount: amount, on: ago(ctx, days))
  end

  defp renew(ctx, fields \\ [])
  defp renew(ctx, ids: :none), do: ctx

  defp renew(ctx, fields) do
    %{ctx | account: StandInSimpleFIN.renew_ids(ctx.simplefin, ctx.account, fields)}
  end

  # Connected again, and after two more syncs, all is as it was.
  defp assert_same(ctx, accounts, transactions) do
    for _ <- 1..3 do
      assert accounts(ctx.conn) == accounts
      assert Enum.sort(transactions(ctx.conn)) == Enum.sort(transactions)
      assert accounts(ctx.conn, "/review") == []
      refute shown(ctx.conn, "/review") =~ "Possible duplicates"
      sync_now(ctx)
    end

    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  describe "disconnecting" do
    test "asks first, then keeps the history and never asks SimpleFIN again", ctx do
      history(ctx)
      connect(ctx)
      before = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      requests = asked(ctx)
      TestClock.advance(ctx.app.clock, day: 1)

      assert {accounts(ctx.conn), transactions(ctx.conn)} == before
      refute shown(ctx.conn, "/connections") =~ "Sync now"
      [{_, path}] = accounts(ctx.conn)
      assert shown(ctx.conn, path) =~ "SimpleFIN is disconnected, so this no longer updates."
      Process.sleep(100)
      assert asked(ctx) == requests
    end

    test "in the middle of a sync ends that", ctx do
      history(ctx)
      StandInSimpleFIN.hold(ctx.simplefin)
      view = open(ctx.conn, "/connections")
      token = StandInSimpleFIN.setup_token(ctx.simplefin)
      view |> form("#connect", connection: %{token: token}) |> render_submit()
      until(fn -> asked(ctx) == 1 end)
      disconnect(ctx)
      StandInSimpleFIN.release(ctx.simplefin)
      connect(ctx)
      assert length(accounts(ctx.conn)) == 1
      assert length(transactions(ctx.conn)) == 5
    end

    test "is for its own User only", ctx do
      connect(ctx)
      path = ctx.conn |> open("/connections") |> render() |> query("a.delete") |> href_of()
      ben = sign_in(ctx.app, "ben")
      assert_raise Spending.Access.NotFound, fn -> live(ben, path) end
    end

    test "says of an old token that it was used", ctx do
      token = StandInSimpleFIN.setup_token(ctx.simplefin)
      connect_simplefin(ctx.conn, token)
      disconnect(ctx)
      view = open(ctx.conn, "/connections")
      view |> form("#connect", connection: %{token: token}) |> render_submit()
      until(fn -> render(view) =~ "You have already connected with this token" end)
    end
  end

  defp href_of(found), do: found |> LazyHTML.attribute("href") |> hd()

  describe "connecting again" do
    for {how, renewed} <- [
          {"with the same ids", [ids: :none]},
          {"with a new id for the Account", [ids: :account]},
          {"with new ids for everything", []}
        ] do
      test "#{how} carries on in the same Account, with what was changed", ctx do
        history(ctx)
        connect(ctx)
        accounts = accounts(ctx.conn)
        path = transaction(ctx.conn, "Bookshop")
        ctx.conn |> open(path) |> form("#edit", edit: %{note: "For Ben"}) |> render_submit()
        before = transactions(ctx.conn)
        disconnect(ctx)
        TestClock.advance(ctx.app.clock, day: 2)
        buy(ctx, "Bakery", amount: "-7")
        ctx = renew(ctx, unquote(renewed))
        connect(ctx)

        assert_same(ctx, accounts, [{"Bakery", "7.00"} | before])
        assert ctx.conn |> open(path) |> render() =~ "For Ben"
      end
    end

    test "after months finds the Account further back", ctx do
      history(ctx)
      connect(ctx)
      accounts = accounts(ctx.conn)
      before = transactions(ctx.conn)
      disconnect(ctx)
      TestClock.advance(ctx.app.clock, day: 80)
      buy(ctx, "Bakery", amount: "-7")
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, [{"Bakery", "7.00"} | before])
    end

    test "a purchase that was Pending settles", ctx do
      history(ctx)
      id = buy(ctx, "Bistro", amount: "-20", pending: true)
      connect(ctx)
      accounts = accounts(ctx.conn)
      before = transactions(ctx.conn)
      disconnect(ctx)
      TestClock.advance(ctx.app.clock, day: 1)
      StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, id, amount: "-24")
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, [{"Bistro", "24.00"} | before -- [{"Bistro", "20.00"}]])
    end

    test "a purchase that is still Pending is there once", ctx do
      history(ctx)
      buy(ctx, "Bistro", amount: "-20", pending: true)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, before)
    end

    test "before disconnecting, the newer one feeds the Account, and then the older again", ctx do
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      TestClock.advance(ctx.app.clock, minute: 1)
      connect(ctx)
      assert {accounts(ctx.conn), transactions(ctx.conn)} == {accounts, before}
      sync_after(ctx, hour: 6)
      sync_after(ctx, hour: 6)
      assert {accounts(ctx.conn), transactions(ctx.conn)} == {accounts, before}

      # The newer one is listed last.
      path =
        ctx.conn
        |> open("/connections")
        |> render()
        |> query("a.delete")
        |> LazyHTML.attribute("href")
        |> List.last()

      ctx.conn |> open(path) |> element("button", "Disconnect") |> render_click()
      buy(ctx, "Bakery", amount: "-7")
      sync_after(ctx, hour: 6)
      assert_same(ctx, accounts, [{"Bakery", "7.00"} | before])
    end

    test "while the bank needs a new sign-in finds the Account once that is done", ctx do
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      ctx = renew(ctx)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
      connect(ctx)
      assert length(accounts(ctx.conn, "/review")) == 1
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
      sync_now(ctx)
      assert_same(ctx, accounts, before)
    end

    test "with the same id for the Account while the bank needs a new sign-in, too", ctx do
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      id = ctx.account
      StandInSimpleFIN.renew_ids(ctx.simplefin, id, id: id)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
      connect(ctx)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
      sync_now(ctx)
      assert_same(ctx, accounts, before)
    end

    test "to a bank that has forgotten some keeps those", ctx do
      lost = buy(ctx, "Kiosk", on: ago(ctx, 5))
      history(ctx)
      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      disconnect(ctx)
      # The same request holds some that the bank still has, and some it hasn't.
      StandInSimpleFIN.remove_transaction(ctx.simplefin, ctx.account, lost)
      StandInSimpleFIN.update_bank(ctx.simplefin, ctx.bank, keeps_days: 30)
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, before)
    end

    test "tells two alike apart by their Transactions", ctx do
      other = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Checking")
      history(ctx)

      for {name, days} <- [{"Florist", 4}, {"Dentist", 20}],
          do: buy(%{ctx | account: other}, name, on: ago(ctx, days))

      connect(ctx)
      {accounts, before} = {accounts(ctx.conn), transactions(ctx.conn)}
      pages = for {_, path} <- accounts, do: shown(ctx.conn, path) =~ "Florist"
      disconnect(ctx)
      StandInSimpleFIN.renew_ids(ctx.simplefin, other)
      ctx = renew(ctx)
      connect(ctx)
      assert_same(ctx, accounts, before)
      assert pages == for({_, path} <- accounts, do: shown(ctx.conn, path) =~ "Florist")
    end
  end

  describe "an Account that isn't recognised for certain" do
    # Nothing was bought, so only the name says it.
    defp unsure(ctx, fields \\ []) do
      connect(ctx)
      [{_, earlier}] = accounts(ctx.conn)
      disconnect(ctx)
      ctx = renew(ctx, fields)
      connect(ctx)
      [{_, ^earlier}, {_, new}] = accounts(ctx.conn)
      assert [{_, ^new}] = accounts(ctx.conn, "/review")
      assert shown(ctx.conn, new) =~ "This may be an Account you had here before."
      {ctx, earlier, new}
    end

    defp add_rule(ctx, account, text) do
      view = open(ctx.conn, "/rules/new")
      rule = %{text: text, account_id: Path.basename(account), new_name: "Flowers"}
      view |> form("#rule", rule: rule) |> render_submit()
      view |> element("#save-new") |> render_click()
    end

    test "is kept apart and To Review, until its User says it's the same", ctx do
      {ctx, earlier, new} = unsure(ctx)
      buy(ctx, "Bakery", amount: "-7")
      sync_now(ctx)
      path = transaction(ctx.conn, "Bakery")
      ctx.conn |> open(path) |> form("#edit", edit: %{note: "For Ben"}) |> render_submit()

      add_rule(ctx, new, "Florist")

      view = open(ctx.conn, new)
      view |> element("button", "It's the same") |> render_click()
      assert_redirect(view, earlier, 10_000)
      assert shown(ctx.conn, "/rules") =~ "Florist"

      assert_same(ctx, [{"Checking", earlier}], [{"Bakery", "7.00"}])
      assert ctx.conn |> open(path) |> render() =~ "For Ben"
      assert shown(ctx.conn, earlier) =~ "$93.00"
      assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, new) end
    end

    test "or that it's another, which isn't asked again", ctx do
      {ctx, earlier, new} = unsure(ctx)
      ctx.conn |> open(new) |> element("button", "It's another Account") |> render_click()
      assert_same(ctx, [{"Checking", earlier}, {"Checking", new}], [])
    end

    test "nor is one with another name and the same Transactions", ctx do
      history(ctx)
      {ctx, earlier, new} = unsure(ctx, name: "Everyday")
      ctx.conn |> open(new) |> element("button", "It's the same") |> render_click()
      before = transactions(ctx.conn)
      assert length(before) == 5
      assert_same(ctx, [{"Everyday", earlier}], before)
    end

    test "nor when two earlier ones are alike", ctx do
      StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Checking", balance: "5")
      connect(ctx)

      [{_, second}] =
        Enum.filter(accounts(ctx.conn), fn {_, path} -> shown(ctx.conn, path) =~ "$5.00" end)

      disconnect(ctx)
      ctx = renew(ctx)
      # The other one comes under its old id, so that one is out of the question.
      connect(ctx)
      assert length(accounts(ctx.conn)) == 3
      [{_, new}] = accounts(ctx.conn, "/review")
      refute new == second
      [asked] = ctx.conn |> open(new) |> render() |> query("#same li a") |> Enum.to_list()
      refute href_of(asked) == second
    end
  end

  test "days that no bank has any more are said to be missing", ctx do
    StandInSimpleFIN.update_bank(ctx.simplefin, ctx.bank, keeps_days: 90)
    history(ctx)
    connect(ctx)
    [{_, path}] = accounts(ctx.conn)
    disconnect(ctx)
    TestClock.advance(ctx.app.clock, day: 200)
    buy(ctx, "Bakery", amount: "-7", on: ago(ctx, 10))
    connect(ctx)
    assert shown(ctx.conn, path) =~ "may lack Transactions from"
    assert length(accounts(ctx.conn)) == 1
  end

  describe "deleting an Account" do
    test "asks first, then no sync brings it back, nor a new token", ctx do
      history(ctx)
      other = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Savings")
      buy(%{ctx | account: other}, "Interest", amount: "2")
      connect(ctx)
      [{"Checking", path}, savings] = Enum.sort(accounts(ctx.conn))
      transaction = transaction(ctx.conn, "Bookshop")
      erase(ctx, path)

      gone = fn ->
        assert accounts(ctx.conn) == [savings]
        assert [{"Interest", _}] = transactions(ctx.conn)
        refute shown(ctx.conn, "/connections") =~ "Checking"
        assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, path) end
        assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, transaction) end
      end

      gone.()
      buy(ctx, "Bakery")
      sync_now(ctx)
      gone.()
      disconnect(ctx)
      connect(ctx)
      gone.()
      assert shown(ctx.conn, "/connections") =~ "1 Account, 1 Transaction"
    end

    test "after it came under another id keeps both away", ctx do
      history(ctx)
      first = ctx.account
      connect(ctx)
      disconnect(ctx)
      ctx = renew(ctx)
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      erase(ctx, path)
      sync_now(ctx)
      assert accounts(ctx.conn) == []
      StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, id: first)
      sync_now(ctx)
      assert accounts(ctx.conn) == []
    end

    test "during a sync holds too", ctx do
      history(ctx)
      connect(ctx)
      [{_, path}] = accounts(ctx.conn)
      StandInSimpleFIN.hold(ctx.simplefin)
      before = asked(ctx)
      view = open(ctx.conn, "/connections")
      view |> element("button", "Sync now") |> render_click()
      until(fn -> asked(ctx) > before end)
      erase(ctx, path)
      StandInSimpleFIN.release(ctx.simplefin)
      settle(ctx)
      assert accounts(ctx.conn) == []
    end

    test "works for a Manual one, and only for who has it", ctx do
      path = add_account(ctx.conn, name: "Wallet")
      ben = sign_in(ctx.app, "ben")
      assert_raise Spending.Access.NotFound, fn -> live(ben, path <> "/delete") end
      erase(ctx, path)
      assert accounts(ctx.conn) == []
    end
  end
end
