defmodule Spending.PendingTest do
  @moduledoc """
  Pending purchases, what settles them, and duplicates. After every sync here,
  what is shown must come to what the bank says, and syncing again must change
  nothing: `sync/1` checks both. `unsure/2` is for when the User has to say first.
  """
  use SpendingWeb.SyncCase, async: true

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  defp amounts(conn), do: for(row <- rows(conn), do: row.amount)

  defp rows(conn, path \\ "/transactions") do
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

  defp total(conn) do
    for amount <- amounts(conn), reduce: Decimal.new(0) do
      sum -> amount |> String.replace(["$", ",", "+"], "") |> Decimal.new() |> Decimal.add(sum)
    end
  end

  defp page(conn, name), do: Enum.find(rows(conn), &(&1.name == name)).path

  # The possible duplicates that are asked about, each with what it may be.
  defp questions(conn, path \\ "/review") do
    for question <- conn |> open(path) |> query(".duplicate"),
        do: question |> LazyHTML.query("li") |> Enum.count()
  end

  defp again(ctx) do
    sync_now(ctx)
    once = {rows(ctx.conn), questions(ctx.conn)}
    sync_now(ctx)
    assert {rows(ctx.conn), questions(ctx.conn)} == once
  end

  defp assert_total(ctx) do
    bank = StandInSimpleFIN.total(ctx.simplefin, ctx.account)
    assert Decimal.equal?(total(ctx.conn), bank), "#{total(ctx.conn)} shown, #{bank} at the bank"
  end

  defp sync(ctx) do
    sync_now(ctx)
    assert_total(ctx)
    again(ctx)
    assert_total(ctx)
    assert questions(ctx.conn) == []
  end

  defp unsure(ctx, questions) do
    sync_now(ctx)
    assert Enum.sort(questions(ctx.conn)) == questions
    again(ctx)
    assert Enum.sort(questions(ctx.conn)) == questions
  end

  defp hold(ctx, description, amount, fields \\ []),
    do: buy(ctx, description, [amount: amount, pending: true] ++ fields)

  defp settle_as(ctx, id, fields \\ []),
    do: StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, id, fields)

  defp remove(ctx, id), do: StandInSimpleFIN.remove_transaction(ctx.simplefin, ctx.account, id)
  defp days(ctx, n), do: TestClock.advance(ctx.app.clock, day: n)

  # The next answer lacks these, and maybe says so.
  defp leaving_out(ctx, ids, error \\ nil) do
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
  defp work_on(ctx, path) do
    view = open(ctx.conn, path)

    fields = %{
      name: "Lunch",
      tags_text: "holiday, ben",
      note: "With Ben",
      category_id: option(view, "Gifts")
    }

    view |> form("#edit", edit: fields) |> render_submit()
  end

  defp assert_work(ctx, amount) do
    assert [%{name: "Lunch", category: "Gifts", tags: ["holiday", "ben"]} = row] =
             Enum.filter(rows(ctx.conn), &(&1.name == "Lunch"))

    assert row.amount == amount
    assert ctx.conn |> open(row.path) |> element("textarea") |> render() =~ "With Ben"
    row
  end

  defp say(ctx, path \\ "/review", button, n \\ 0) do
    view = open(ctx.conn, path)
    selector = if button == :same, do: "[phx-click=same]", else: "[phx-click=separate]"
    [event | _] = view |> query(selector) |> Enum.drop(n)
    [gone] = LazyHTML.attribute(event, "phx-value-gone")
    came = event |> LazyHTML.attribute("phx-value-came") |> List.first()
    came = if came, do: "[phx-value-came='#{came}']", else: ""
    view |> element("#{selector}[phx-value-gone='#{gone}']#{came}") |> render_click()
  end

  describe "a Pending purchase" do
    test "counts at once, and says that it is Pending", ctx do
      hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      assert [%{amount: "-$20.00", pending: true}] = rows(ctx.conn)
      assert_total(ctx)
    end

    for {how, fields, amount} <- [
          {"under a new id", [], "-$20.00"},
          {"with a tip", [amount: "-24.00"], "-$24.00"},
          {"with a tip under its own id", [amount: "-24.00", id: :same], "-$24.00"},
          {"with only a day, and the shop's number",
           [description: "CORNER BISTRO #123 SEATTLE WA", transacted_at: nil], "-$20.00"}
        ] do
      test "that settles #{how} is replaced, with all the User's work on it", ctx do
        id = hold(ctx, "CORNER BISTRO", "-20")
        connect(ctx)
        work_on(ctx, page(ctx.conn, "Corner Bistro"))
        path = page(ctx.conn, "Lunch")
        days(ctx, 2)
        fields = unquote(fields)
        settle_as(ctx, id, if(fields[:id], do: Keyword.put(fields, :id, id), else: fields))
        sync(ctx)
        assert %{pending: false, path: ^path} = assert_work(ctx, unquote(amount))
        assert length(rows(ctx.conn)) == 1
      end
    end

    test "one refunded settles as well", ctx do
      id = hold(ctx, "Corner Bistro", "20")
      connect(ctx)
      settle_as(ctx, id)
      sync(ctx)
      assert [%{amount: "+$20.00", pending: false}] = rows(ctx.conn)
    end

    test "that the bank dropped goes away", ctx do
      buy(ctx, "Bakery")
      id = hold(ctx, "Grand Hotel", "-200")
      connect(ctx)
      remove(ctx, id)
      sync(ctx)
      assert amounts(ctx.conn) == ["-$1.00"]
    end

    test "goes away only after a complete, error-free answer", ctx do
      day_before = buy(ctx, "Bakery")
      id = hold(ctx, "Grand Hotel", "-200")
      connect(ctx)
      hours = fn -> TestClock.advance(ctx.app.clock, hour: 1) end
      hours.()
      remove(ctx, id)

      for answer <- [
            {500, "oops"},
            &%{&1 | accounts: []},
            &%{&1 | errlist: [%{code: "gen.", msg: "Later"}]},
            &%{&1 | errlist: [%{code: "con.auth", msg: "Later", conn_id: ctx.bank}]}
          ] do
        StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, answer)
        sync_now(ctx)
        assert Enum.sort(amounts(ctx.conn)) == ["-$1.00", "-$200.00"]
      end

      # Nothing says so, but what is known to be there isn't.
      leaving_out(ctx, [day_before])
      sync_now(ctx)
      assert Enum.sort(amounts(ctx.conn)) == ["-$1.00", "-$200.00"]
      sync(ctx)
      assert amounts(ctx.conn) == ["-$1.00"]
    end

    test "that is gone for a while before it settles keeps the User's work", ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      remove(ctx, id)
      sync(ctx)
      assert rows(ctx.conn) == []
      days(ctx, 1)
      buy(ctx, "Corner Bistro", amount: "-23")
      sync(ctx)
      assert_work(ctx, "-$23.00")
    end

    test "that comes back, or gets another id while Pending, keeps it too", ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      leaving_out(ctx, [id])
      sync_now(ctx)
      assert rows(ctx.conn) == []
      sync(ctx)
      assert_work(ctx, "-$20.00")
      StandInSimpleFIN.change_transaction(ctx.simplefin, ctx.account, id, id: "other")
      sync(ctx)
      assert assert_work(ctx, "-$20.00").pending
    end

    test "that settled while the bank was broken for months is replaced", ctx do
      buy(ctx, "Known", on: ~D[2026-06-14])
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
      days(ctx, 3)
      settle_as(ctx, id, amount: "-22")
      sync_now(ctx)
      days(ctx, 100)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
      sync(ctx)
      assert_work(ctx, "-$22.00")
      assert length(rows(ctx.conn)) == 2
    end

    test "that settles while the first sync still walks back is replaced", ctx do
      buy(ctx, "Old", on: ~D[2026-04-01])
      id = hold(ctx, "Corner Bistro", "-20")
      StandInSimpleFIN.hold(ctx.simplefin)
      StandInSimpleFIN.release(ctx.simplefin, 1)
      view = open(ctx.conn, "/connections")
      token = StandInSimpleFIN.setup_token(ctx.simplefin)
      view |> form("#connect", connection: %{token: token}) |> render_submit()
      until(fn -> amounts(ctx.conn) == ["-$20.00"] end)
      settle_as(ctx, id)
      StandInSimpleFIN.release(ctx.simplefin)
      until(fn -> render(view) =~ "All your history is in" end)
      assert amounts(ctx.conn) == ["-$20.00", "-$1.00"]
      sync(ctx)
      refute hd(rows(ctx.conn)).pending
    end
  end

  describe "purchases that are both real both count" do
    test "two alike, Pending or not, from the first to the last", ctx do
      ids = for _ <- 1..2, do: hold(ctx, "Coffee Cart", "-4")
      for _ <- 1..2, do: buy(ctx, "Bakery")
      connect(ctx)
      assert_total(ctx)
      sync(ctx)
      for id <- ids, do: settle_as(ctx, id)
      sync(ctx)
      assert Enum.sort(amounts(ctx.conn)) == ["-$1.00", "-$1.00", "-$4.00", "-$4.00"]
    end

    test "two alike of which one settles first", ctx do
      [first, second] = for _ <- 1..2, do: hold(ctx, "Coffee Cart", "-4")
      connect(ctx)
      settle_as(ctx, first)
      sync(ctx)
      assert ctx.conn |> rows() |> Enum.map(& &1.pending) |> Enum.sort() == [false, true]
      settle_as(ctx, second)
      sync(ctx)
      assert amounts(ctx.conn) == ["-$4.00", "-$4.00"]
    end

    test "two at one shop that settle together each keep their work", ctx do
      small = hold(ctx, "Coffee Cart", "-4")
      large = hold(ctx, "Coffee Cart", "-5")
      connect(ctx)
      work_on(ctx, Enum.find(rows(ctx.conn), &(&1.amount == "-$5.00")).path)
      settle_as(ctx, small)
      settle_as(ctx, large)
      sync(ctx)
      assert_work(ctx, "-$5.00")
      assert length(rows(ctx.conn)) == 2
    end

    test "a new one beside one that is still Pending", ctx do
      id = hold(ctx, "Coffee Cart", "-4")
      connect(ctx)
      buy(ctx, "Coffee Cart", amount: "-4")
      sync(ctx)
      assert length(rows(ctx.conn)) == 2
      settle_as(ctx, id)
      sync(ctx)
      assert length(rows(ctx.conn)) == 2
    end

    test "one at another shop, too dear, too late or the other way is no match", ctx do
      connect(ctx)

      for {name, amount, later} <- [
            {"Another Shop", "-20", 0},
            {"Corner Bistro", "-45", 0},
            {"Corner Bistro", "-19", 0},
            {"Corner Bistro", "20", 0},
            {"Corner Bistro", "-20", 30}
          ] do
        id = hold(ctx, "Corner Bistro", "-20")
        sync(ctx)
        work_on(ctx, Enum.find(rows(ctx.conn), & &1.pending).path)
        days(ctx, later)
        remove(ctx, id)
        buy(ctx, name, amount: amount)
        sync(ctx)
        refute Enum.any?(rows(ctx.conn), &(&1.name == "Lunch")), "#{name} #{amount} #{later}"
        # Out of the way of the next
        days(ctx, 30)
      end
    end
  end

  test "a settled one that the bank gives another id is the same one", ctx do
    id = buy(ctx, "Corner Bistro", amount: "-20")
    connect(ctx)
    work_on(ctx, page(ctx.conn, "Corner Bistro"))
    StandInSimpleFIN.change_transaction(ctx.simplefin, ctx.account, id, id: "other")
    sync(ctx)
    assert_work(ctx, "-$20.00")
    assert length(rows(ctx.conn)) == 1
  end

  describe "more than one possible match" do
    # A Pending one, and two that may have settled it
    defp two_fit(ctx) do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      settle_as(ctx, id, amount: "-24")
      buy(ctx, "Corner Bistro", amount: "-20")
      unsure(ctx, [2])
      assert Enum.sort(amounts(ctx.conn)) == ["-$20.00", "-$20.00", "-$24.00"]
      assert length(rows(ctx.conn, "/review")) == 3
    end

    test "keeps them all To Review, and one click says which it became", ctx do
      two_fit(ctx)
      view = open(ctx.conn, "/review")

      [came] =
        for li <- query(view, ".duplicate li"),
            text(li) =~ "24.00",
            do: li |> LazyHTML.query("button") |> LazyHTML.attribute("phx-value-came") |> hd()

      view |> element("[phx-click=same][phx-value-came='#{came}']") |> render_click()
      assert query(view, ".duplicate") |> Enum.empty?()
      sync(ctx)
      refute assert_work(ctx, "-$24.00").pending
      assert length(rows(ctx.conn)) == 2

      for _ <- 1..3, do: sync_after(ctx, day: 1)
      assert_total(ctx)
      assert questions(ctx.conn) == []
      assert StandInSimpleFIN.misuse(ctx.simplefin) == []
    end

    test "or that each is a purchase of its own, for good", ctx do
      two_fit(ctx)
      # The Pending one did settle, as something the bank didn't tell before.
      say(ctx, :separate)
      assert questions(ctx.conn) == []

      for _ <- 1..3 do
        sync_after(ctx, day: 1)
        assert length(rows(ctx.conn)) == 3
        assert questions(ctx.conn) == []
      end

      buy(ctx, "Corner Bistro", amount: "-21")
      sync(ctx)
      refute assert_work(ctx, "-$21.00").pending
      assert length(rows(ctx.conn)) == 3
    end

    test "the answer can be undone", ctx do
      two_fit(ctx)
      before = rows(ctx.conn)

      for button <- [:same, :separate] do
        say(ctx, button)
        assert questions(ctx.conn) == []
        ctx.conn |> open("/transactions") |> element("#undo") |> render_click()
        assert questions(ctx.conn) == [2]
        assert Enum.sort(rows(ctx.conn)) == Enum.sort(before)
        unsure(ctx, [2])
      end
    end

    test "the page of each one asks too", ctx do
      two_fit(ctx)
      [pending] = for row <- rows(ctx.conn), row.pending, do: row.path
      [first, _] = for row <- rows(ctx.conn), not row.pending, do: row.path
      assert questions(ctx.conn, pending) == [2]
      assert questions(ctx.conn, first) == [1]
      # The one that is asked about goes into the other, so that is where it leads.
      view = open(ctx.conn, first)
      view |> element("[phx-click=same]") |> render_click()
      assert_redirect(view, pending, 10_000)
      assert questions(ctx.conn, pending) == []
      assert_error_sent(404, fn -> get(ctx.conn, first) end)
    end

    test "work on both is kept when they turn out to be one", ctx do
      two_fit(ctx)
      [first, _] = for row <- rows(ctx.conn), not row.pending, do: row.path

      ctx.conn
      |> open(first)
      |> form("#edit", edit: %{tags_text: "ben, june", note: "Tip in cash"})
      |> render_submit()

      say(ctx, first, :same)
      [row] = Enum.filter(rows(ctx.conn), &(&1.name == "Lunch"))
      assert row.tags == ["holiday", "ben", "june"]
      note = ctx.conn |> open(row.path) |> element("textarea") |> render()
      assert note =~ "With Ben"
      assert note =~ "Tip in cash"
    end

    test "two Pending ones for one that settled: the other was dropped", ctx do
      [first, second] = for _ <- 1..2, do: hold(ctx, "Coffee Cart", "-4")
      connect(ctx)
      settle_as(ctx, first)
      remove(ctx, second)
      unsure(ctx, [1, 1])
      say(ctx, :same)
      assert questions(ctx.conn) == []
      sync(ctx)
      assert [%{pending: false}] = rows(ctx.conn)
    end

    test "what an answer with errors leaves open, the next good one settles", ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      work_on(ctx, page(ctx.conn, "Corner Bistro"))
      settle_as(ctx, id)
      # It might be there still, and the settled one another.
      leaving_out(ctx, [], "Not all of it came")
      sync_now(ctx)
      assert questions(ctx.conn) == [1]
      assert length(rows(ctx.conn)) == 2
      sync(ctx)
      refute assert_work(ctx, "-$20.00").pending
      assert length(rows(ctx.conn)) == 1
    end

    test "nor is one lost that an answer with errors left out", ctx do
      id = hold(ctx, "Corner Bistro", "-20")
      connect(ctx)
      buy(ctx, "Corner Bistro", amount: "-20")
      leaving_out(ctx, [id], "Not all of it came")
      sync_now(ctx)
      assert length(rows(ctx.conn)) == 2
      sync(ctx)
      assert length(rows(ctx.conn)) == 2
    end

    test "nobody else is asked, or can answer", ctx do
      two_fit(ctx)
      ben = sign_in(ctx.app, "ben")
      assert questions(ben) == []
      view = open(ctx.conn, "/review")
      [event | _] = Enum.to_list(query(view, "[phx-click=same]"))
      [gone] = LazyHTML.attribute(event, "phx-value-gone")
      [came] = LazyHTML.attribute(event, "phx-value-came")
      Process.flag(:trap_exit, true)

      for click <- ["same", "separate"] do
        view = open(ben, "/review")
        target = view |> with_target("#duplicates")
        catch_exit(render_click(target, click, %{"gone" => gone, "came" => came}))
      end

      assert questions(ctx.conn) == [2]
    end

    test "answering what was just answered in another window changes nothing", ctx do
      two_fit(ctx)
      view = open(ctx.conn, "/review")
      say(ctx, :separate)
      [event | _] = Enum.to_list(query(view, "[phx-click=same]"))
      [came] = LazyHTML.attribute(event, "phx-value-came")
      view |> element("[phx-click=same][phx-value-came='#{came}']") |> render_click()
      assert query(view, ".duplicate") |> Enum.empty?()
      assert length(rows(ctx.conn)) == 3
    end
  end
end
