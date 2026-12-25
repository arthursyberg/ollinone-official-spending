defmodule Spending.SyncGapsTest do
  @moduledoc "What a broken bank or a new Account lacks is brought in later, and what can't be is shown."
  use SpendingWeb.SyncCase, async: true

  test "a broken bank is explained, holds nobody up, and its gap fills in once it's fixed", ctx do
    city = StandInSimpleFIN.add_bank(ctx.simplefin, "City Bank")
    savings = StandInSimpleFIN.add_account(ctx.simplefin, city, name: "Savings")
    for day <- [1, 40], do: buy(ctx, "Before #{day}.", on: Date.add(~D[2026-06-15], -day))
    connect(ctx)
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, "Please sign in again")

    # 210 days, a month at a time
    for month <- 1..7 do
      buy(ctx, "Missed #{month}.")
      fields = [description: "Interest #{month}.", amount: "2"]
      StandInSimpleFIN.add_transaction(ctx.simplefin, savings, fields)
      before = asked(ctx)
      sync_after(ctx, day: 30)
      assert asked(ctx) == before + 1
    end

    list = shown(ctx.conn, "/transactions")
    for month <- 1..7, do: assert(count(list, "Interest #{month}. ") == 1)
    refute list =~ "Missed"
    assert list =~ "Before 1."

    page = account_page(ctx.conn, "Checking")
    assert page =~ "SimpleFIN says about Village Bank: Please sign in again"
    assert page =~ "Sign in to this bank again at SimpleFIN"
    assert page =~ "Updated Jun 15, 2026"
    page = account_page(ctx.conn, "Savings")
    refute page =~ "Please sign in again"
    assert page =~ "Updated Jan 11, 2027"
    assert shown(ctx.conn, "/connections") =~ "Please sign in again"

    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
    sync_now(ctx)
    list = shown(ctx.conn, "/transactions")
    for month <- 1..7, do: assert(count(list, "Missed #{month}. ") == 1, "month #{month}")
    page = account_page(ctx.conn, "Checking")
    refute page =~ "Please sign in again"
    refute page =~ "may lack"
    assert page =~ "Updated Jan 11, 2027"
    assert StandInSimpleFIN.misuse(ctx.simplefin) == []

    # And then it asks for the latest days only.
    before = asked(ctx)
    sync_now(ctx)
    assert asked(ctx) == before + 1
  end

  test "a bank that was broken when it was connected brings its history once it's fixed", ctx do
    for day <- [3, 100, 200], do: buy(ctx, "Day #{day}.", on: Date.add(~D[2026-06-15], -day))
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)
    connect(ctx)
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
    sync_now(ctx)
    page = account_page(ctx.conn, "Checking")
    for day <- [3, 100, 200], do: assert(count(page, "Day #{day}. ") == 1)
    refute page =~ "may lack"
  end

  test "so does one that broke in the middle of the first sync", ctx do
    for day <- [3, 60, 100], do: buy(ctx, "Day #{day}.", on: Date.add(~D[2026-06-15], -day))

    broken = fn set ->
      error = %{code: "con.auth", msg: "Sign in", conn_id: ctx.bank}
      %{set | errlist: [error], accounts: Enum.map(set.accounts, &%{&1 | transactions: []})}
    end

    StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, & &1)
    StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, broken)
    connect(ctx)
    page = account_page(ctx.conn, "Checking")
    refute page =~ "Day 60."
    assert page =~ "Sign in to this bank again"
    sync_now(ctx)
    page = account_page(ctx.conn, "Checking")
    for day <- [3, 60, 100], do: assert(count(page, "Day #{day}. ") == 1)
  end

  test "a long gap is filled over several days if today's requests don't suffice", ctx do
    buy(ctx, "Known", on: ~D[2026-06-14])
    connect(ctx)
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank)

    for month <- 1..10 do
      buy(ctx, "Missed #{month}.")
      sync_after(ctx, day: 30)
    end

    for _ <- 1..16, do: sync_now(ctx)
    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, nil)
    sync_now(ctx)
    page = account_page(ctx.conn, "Checking")
    assert page =~ "Missed 1."
    assert page =~ "Missed 10."
    refute page =~ "Missed 7."

    sync_after(ctx, day: 1)
    page = account_page(ctx.conn, "Checking")
    for month <- 1..10, do: assert(count(page, "Missed #{month}. ") == 1, "month #{month}")
    refute page =~ "may lack"
    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  test "a gap is still filled after weeks of answers that left it out", ctx do
    buy(ctx, "Old one", on: ~D[2026-06-14])
    connect(ctx)
    buy(ctx, "Left out")

    for _ <- 1..4 do
      StandInSimpleFIN.answer_next(ctx.simplefin, :accounts, &%{&1 | accounts: []})
      sync_after(ctx, day: 15)
    end

    sync_now(ctx)
    page = account_page(ctx.conn, "Checking")
    assert count(page, "Left out ") == 1
    refute page =~ "may lack"
  end

  test "an Account added at SimpleFIN later comes with its history", ctx do
    connect(ctx)
    card = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Card")

    for day <- [2, 100, 300] do
      fields = [description: "Day #{day}.", on: Date.add(~D[2026-06-15], -day)]
      StandInSimpleFIN.add_transaction(ctx.simplefin, card, fields)
    end

    sync_after(ctx, hour: 6)
    page = account_page(ctx.conn, "Card")
    for day <- [2, 100, 300], do: assert(count(page, "Day #{day}. ") == 1)
    refute page =~ "may lack"
    assert StandInSimpleFIN.misuse(ctx.simplefin) == []
  end

  describe "a part of a gap that can't be filled is shown" do
    setup ctx do
      small = StandInSimpleFIN.add_bank(ctx.simplefin, "Small Bank", keeps_days: 30)
      %{small: small, account: StandInSimpleFIN.add_account(ctx.simplefin, small, name: "Small")}
    end

    defp away(ctx, days) do
      buy(ctx, "Known", on: ~D[2026-06-14])
      connect(ctx)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.small)
      TestClock.advance(ctx.app.clock, day: 5)
      buy(ctx, "Lost")
      sync_after(ctx, day: days - 10)
      buy(ctx, "Found")
      sync_after(ctx, day: 5)
      StandInSimpleFIN.break_bank(ctx.simplefin, ctx.small, nil)
      sync_now(ctx)
    end

    test "when the bank no longer has it", ctx do
      away(ctx, 60)
      page = account_page(ctx.conn, "Small")
      assert page =~ "Small may lack Transactions from Jun 15, 2026 to Aug 9, 2026"
      assert page =~ "Found"
      refute page =~ "Lost"
      assert shown(ctx.conn, "/connections") =~ "Small may lack Transactions"
      refute account_page(ctx.conn, "Checking") =~ "may lack"

      # It stays, and doesn't grow.
      sync_after(ctx, day: 1)
      page = account_page(ctx.conn, "Small")
      assert count(page, "may lack") == 1
      assert page =~ "from Jun 15, 2026 to Aug 9, 2026"
    end

    test "also when it is a short one", ctx do
      away(ctx, 36)
      assert account_page(ctx.conn, "Small") =~ "from Jun 15, 2026 to Jul 16, 2026"
    end

    test "when it is over a year", ctx do
      away(ctx, 500)
      assert account_page(ctx.conn, "Small") =~ "from Jun 15, 2026 to Oct 23, 2027"
      assert StandInSimpleFIN.misuse(ctx.simplefin) == []
    end
  end
end
