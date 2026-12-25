defmodule Spending.SyncRecoveryTest do
  @moduledoc "Syncs carry on by themselves after bad answers and restarts, and delete nothing."
  use SpendingWeb.SyncCase, async: true

  test "no bad answer deletes anything, and the next good one makes up for it", ctx do
    buy(ctx, "Old one", on: ~D[2026-06-14])
    connect(ctx)

    error = fn code, fields ->
      &%{&1 | errlist: [Map.merge(%{code: code, msg: "Try again later"}, Map.new(fields))]}
    end

    lose = fn set -> %{set | accounts: Enum.map(set.accounts, &%{&1 | transactions: []})} end

    answers = [
      {:no_answer, "gives no proper answer"},
      {{500, "oops"}, "gives no proper answer"},
      {{200, ~s({"accounts": [)}, "gives no proper answer"},
      {{200, "[]"}, "gives no proper answer"},
      {{402, "Pay"}, "wants to be paid"},
      {{403, "Forbidden"}, "no longer accepts"},
      {&%{&1 | accounts: []}, "had nothing about Checking"},
      {lose, "left out Transactions"},
      {fn set -> error.("act.missingdata", account_id: ctx.account).(lose.(set)) end,
       "SimpleFIN says about Checking: Try again later"},
      {fn set -> error.("gen.", []).(lose.(set)) end, "SimpleFIN says: Try again later"},
      {fn set -> error.("con.new", conn_id: ctx.bank).(lose.(set)) end,
       "SimpleFIN says about Village Bank: Try again later"}
    ]

    for {{answer, said}, n} <- Enum.with_index(answers) do
      updated = Regex.run(~r/Updated .*? [AP]M/, account_page(ctx.conn, "Checking"))
      TestClock.advance(ctx.app.clock, minute: 1)
      buy(ctx, "New #{n}.")
      StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, answer)
      sync_after(ctx, hour: 6)

      page = account_page(ctx.conn, "Checking")
      assert page =~ said
      assert page =~ "Old one"
      assert Regex.run(~r/Updated .*? [AP]M/, page) == updated, said
      for m <- 0..n//1, m < n, do: assert(page =~ "New #{m}.")
      assert shown(ctx.conn, "/connections") =~ said

      sync_now(ctx)
      page = account_page(ctx.conn, "Checking")
      assert count(page, "New #{n}. ") == 1, said
      refute page =~ said
      refute page =~ "may lack"
    end

    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  test "no answer is asked for again soon, then ever less often", ctx do
    connect(ctx)
    # From here, the next one that comes anyway is six hours away.
    [next] = next_syncs(ctx)
    sync_after(ctx, second: DateTime.diff(next, TestClock.now(ctx.app.clock)))
    for _ <- 1..9, do: StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, {500, "oops"})
    sync_now(ctx)

    for minutes <- [1, 4, 16] do
      before = asked(ctx)
      TestClock.advance(ctx.app.clock, second: minutes * 60 - 1)
      Process.sleep(120)
      assert asked(ctx) == before
      sync_after(ctx, second: 1)
    end
  end

  test "a first sync that got no answer carries on by itself", ctx do
    StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, :no_answer)
    {:ok, view, _} = live(ctx.conn, "/connections")
    token = StandInSimpleFIN.setup_token(ctx.simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> render(view) =~ "gives no proper answer" end)
    TestClock.advance(ctx.app.clock, minute: 1)
    until(fn -> render(view) =~ "All your history is in" end)
    assert shown(ctx.conn, "/") =~ "Checking"
  end

  test "a slow answer is waited for, and a second sync doesn't start meanwhile", ctx do
    connect(ctx)
    buy(ctx, "Slowly")
    StandInSimpleFIN.hold(ctx.simplefin)
    before = asked(ctx)
    {:ok, view, _} = live(ctx.conn, "/connections")

    [id] =
      view
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("[phx-value-id]")
      |> LazyHTML.attribute("phx-value-id")

    view |> element("button", "Sync now") |> render_click()
    until(fn -> asked(ctx) == before + 1 end)
    assert has_element?(view, "button[disabled]", "Syncing")
    render_click(view, "sync", %{"id" => id})
    TestClock.advance(ctx.app.clock, minute: 5)
    Process.sleep(200)
    assert asked(ctx) == before + 1
    StandInSimpleFIN.release(ctx.simplefin)
    until(fn -> has_element?(view, "button:not([disabled])", "Sync now") end)
    assert shown(ctx.conn, "/transactions") =~ "Slowly"
  end

  test "a sync cut short by a restart is done again at the start", ctx do
    connect(ctx)
    buy(ctx, "Cut short")
    StandInSimpleFIN.hold(ctx.simplefin)
    before = asked(ctx)
    {:ok, view, _} = live(ctx.conn, "/connections")
    view |> element("button", "Sync now") |> render_click()
    until(fn -> asked(ctx) == before + 1 end)
    ctx = restart(ctx, fn -> StandInSimpleFIN.release(ctx.simplefin) end)
    until(fn -> shown(ctx.conn, "/transactions") =~ "Cut short" end)
    settle(ctx)
    assert count(shown(ctx.conn, "/transactions"), "Cut short ") == 1
  end

  test "what was missed while Spending was off comes in at the start", ctx do
    connect(ctx)

    ctx =
      restart(ctx, fn ->
        TestClock.advance(ctx.app.clock, day: 2)
        buy(ctx, "While off")
        TestClock.advance(ctx.app.clock, day: 70)
      end)

    until(fn -> shown(ctx.conn, "/transactions") =~ "While off" end)
    settle(ctx)
    refute account_page(ctx.conn, "Checking") =~ "may lack"
  end

  test "an Account that can't be saved doesn't undo the others", ctx do
    savings = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Savings")
    connect(ctx)

    TestDatabase.query!(
      ctx.app.database,
      "ALTER TABLE transactions ADD CONSTRAINT no_poison CHECK (description <> 'Poison')"
    )

    buy(ctx, "Good")
    buy(ctx, "Poison")

    fields = [description: "Interest", amount: "1"]
    StandInSimpleFIN.add_transaction(ctx.simplefin, savings, fields)
    sync_now(ctx)
    list = shown(ctx.conn, "/transactions")
    assert list =~ "Interest"
    # An Account is saved whole or not at all.
    refute list =~ "Good"
    page = account_page(ctx.conn, "Checking")
    assert page =~ "Spending couldn't save what came for Checking"
    assert page =~ "$100.00"

    TestDatabase.query!(ctx.app.database, "ALTER TABLE transactions DROP CONSTRAINT no_poison")
    sync_now(ctx)
    page = account_page(ctx.conn, "Checking")
    assert page =~ "Good"
    refute page =~ "couldn't save"
  end
end
