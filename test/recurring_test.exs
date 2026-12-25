defmodule Spending.RecurringTest do
  @moduledoc "Bills, subscriptions and paychecks, found by themselves from what repeats."
  use SpendingWeb.RecurringCase, async: true

  setup do
    app = start_spending()
    conn = sign_in(app, "ana")
    %{app: app, conn: conn, account: add_account(conn, name: "Checking")}
  end

  # Today is Jun 15, 2026, a Monday.

  test "weekly, monthly, quarterly and yearly ones have their yearly cost and next date", ctx do
    repeat(ctx, "Cleaner", ["40"], ~w(2026-05-21 2026-05-28 2026-06-04 2026-06-11))
    repeat(ctx, "Streaming", ["15.49"], ~w(2026-04-05 2026-05-05 2026-06-05))
    repeat(ctx, "Water", ["90"], ~w(2025-12-10 2026-03-10 2026-06-08))
    repeat(ctx, "Domain", ["12"], ~w(2025-06-05 2026-06-08))
    repeat(ctx, "Acme Payroll", ["2000"], ~w(2026-05-08 2026-05-22 2026-06-05), "credit")

    assert %{amount: "−$40.00", yearly: "$2,080.00", next: "Jun 18, 2026", every: "Every week"} =
             bill(ctx.conn, "Cleaner")

    assert %{
             amount: "−$15.49",
             yearly: "$185.88",
             next: "Jul 5, 2026",
             every: "Every month"
           } = bill(ctx.conn, "Streaming")

    assert %{yearly: "$360.00", every: "Every three months"} = bill(ctx.conn, "Water")
    assert %{yearly: "$12.00", every: "Every year"} = bill(ctx.conn, "Domain")

    assert %{
             amount: "+$2,000.00",
             yearly: "$52,000.00",
             next: "Jun 19, 2026",
             every: "Every two weeks"
           } = paycheck(ctx.conn, "Acme Payroll")

    # What bills come to in a year
    assert shown(ctx.conn, "/bills") =~ "$2,637.88 a year"
  end

  test "so do those every two and six months", ctx do
    repeat(ctx, "Water", ["90"], ~w(2026-02-10 2026-04-09 2026-06-08))
    repeat(ctx, "Car Insurance", ~w(410 410 432), ~w(2025-06-03 2025-12-02 2026-06-03))

    assert %{yearly: "$540.00", next: "Aug 9, 2026", every: "Every two months"} =
             bill(ctx.conn, "Water")

    assert %{yearly: "$864.00", next: "Dec 3, 2026", every: "Every six months"} =
             bill(ctx.conn, "Car Insurance")
  end

  test "one that varies has come, whatever it came to", ctx do
    days = ~w(2026-02-12 2026-03-12 2026-04-14 2026-05-11 2026-06-12)
    repeat(ctx, "City Power", ~w(130 98 98 98 74), days)
    assert %{next: "Jul 12, 2026", amount: "−$74.00"} = bill(ctx.conn, "City Power")
    TestClock.advance(ctx.app.clock, day: 7)
    refute shown(ctx.conn, "/bills") =~ "hasn't come"
  end

  test "amounts and days may vary a little", ctx do
    repeat(ctx, "City Power", ~w(80 95 86 92), ~w(2026-03-12 2026-04-14 2026-05-11 2026-06-12))
    assert %{amount: "−$91.00", every: "Every month"} = bill(ctx.conn, "City Power")
  end

  test "one at the end of the month stays there", ctx do
    repeat(ctx, "Rent", ["1500"], ~w(2026-01-31 2026-02-28 2026-03-31 2026-04-30 2026-05-31))
    assert %{next: "Jun 30, 2026"} = bill(ctx.conn, "Rent")
  end

  test "what only happens often is no bill", ctx do
    # The same coffee nearly every day
    days = for n <- 1..20, rem(n, 4) != 0, do: to_string(Date.add(~D[2026-05-25], n))
    repeat(ctx, "Coffee", ["4.50"], days)
    repeat(ctx, "Corner Market", ~w(12 80 31), ~w(2026-04-05 2026-05-05 2026-06-05))
    repeat(ctx, "Bookshop", ["20"], ~w(2026-04-02 2026-05-19 2026-06-01))
    assert bills(ctx.conn) == []
  end

  test "two from one place are told apart, also among other purchases there", ctx do
    repeat(ctx, "Apple", ["2.99"], ~w(2026-04-03 2026-05-03 2026-06-03))
    repeat(ctx, "Apple", ["10.99"], ~w(2026-04-03 2026-05-03 2026-06-03))
    repeat(ctx, "Amazon", ["14.99"], ~w(2026-04-10 2026-05-10 2026-06-10))
    repeat(ctx, "Amazon", ~w(13.10 16 15.20 71), ~w(2026-04-18 2026-04-29 2026-05-13 2026-06-02))

    assert [{"Amazon", "−$14.99"}, {"Apple", "−$10.99"}, {"Apple", "−$2.99"}] =
             ctx.conn |> bills() |> Enum.map(&{&1.name, &1.amount}) |> Enum.sort()
  end

  test "paid twice a month, it is two paychecks a month", ctx do
    days = ~w(2026-03-15 2026-03-31 2026-04-15 2026-04-30 2026-05-15 2026-05-31)
    repeat(ctx, "Acme Payroll", ["1000"], days, "credit")

    assert [%{next: "Jun 15, 2026"}, %{next: "Jun 30, 2026"}] =
             ctx.conn |> paychecks() |> Enum.sort_by(& &1.next)
  end

  test "a price rise, one that is new and one that didn't come are said", ctx do
    add_transaction(ctx.conn, ctx.account, description: "Shoes", date: "2025-11-02")
    days = ~w(2026-01-08 2026-02-08 2026-03-08 2026-04-08 2026-05-08 2026-06-08)
    repeat(ctx, "Streaming", ~w(10 10 10 10 16 16), days)
    repeat(ctx, "Gym", ["30"], ~w(2026-02-01 2026-03-01 2026-04-01 2026-05-01))
    repeat(ctx, "Music", ["9"], ~w(2026-04-09 2026-05-09 2026-06-09))

    assert %{amount: "−$16.00", text: text} = bill(ctx.conn, "Streaming")
    assert text =~ "Went up from $10.00 to $16.00 on May 8, 2026"
    refute text =~ "New"
    assert %{next: "Jul 1, 2026", text: text} = bill(ctx.conn, "Gym")
    assert text =~ "It was expected on Jun 1, 2026, but hasn't come"
    assert bill(ctx.conn, "Music").text =~ "New"

    # By then it has ended.
    TestClock.advance(ctx.app.clock, day: 25)
    refute "Gym" in names(ctx.conn)
    assert "Streaming" in names(ctx.conn)
  end

  test "what moved between own Accounts is no bill", ctx do
    savings = add_account(ctx.conn, name: "Savings")
    days = ~w(2026-04-05 2026-05-05 2026-06-05)
    repeat(ctx, "To savings", ["200"], days)
    repeat(%{ctx | account: savings}, "From checking", ["200"], days, "credit")
    assert bills(ctx.conn) == []
    assert paychecks(ctx.conn) == []
  end

  test "the next ones are shown along a path, in order", ctx do
    repeat(ctx, "Streaming", ["15.49"], ~w(2026-04-05 2026-05-05 2026-06-05))
    repeat(ctx, "Internet", ["65"], ~w(2026-03-27 2026-04-27 2026-05-27))
    repeat(ctx, "Acme Payroll", ["2000"], ~w(2026-04-01 2026-05-01 2026-06-01), "credit")

    assert [
             "Internet, Jun 27 −$65.00",
             "Acme Payroll, Jul 1 +$2,000.00",
             "Streaming, Jul 5 −$15.49" | _
           ] = coming_up(ctx.conn)

    # By the end of the month, and with one that is a little late.
    assert expected(ctx.conn) == "Still expected up to Jun 30, 2026: $65.00 in bills"
    TestClock.advance(ctx.app.clock, day: 17)

    assert expected(ctx.conn) ==
             "Still expected up to Jul 31, 2026: $145.49 in bills $2,000.00 coming in"
  end

  test "a calendar shows what came and what is expected, for any month", ctx do
    repeat(ctx, "Streaming", ["15.49"], ~w(2026-04-05 2026-05-05 2026-06-05))
    repeat(ctx, "Internet", ["65"], ~w(2026-03-27 2026-04-27 2026-05-27))

    assert calendar(ctx.conn) == %{
             "2026-06-05" => ["Came: Streaming −$15.49"],
             "2026-06-27" => ["Internet −$65.00"]
           }

    {:ok, view, _} = live(ctx.conn, "/bills")
    view |> element("#calendar a", "Month after") |> render_click()

    assert calendar_of(view) == %{
             "2026-07-05" => ["Streaming −$15.49"],
             "2026-07-27" => ["Internet −$65.00"]
           }
  end

  test "a bill that just came is shown before it has a Category", ctx do
    [path | _] = repeat(ctx, "Streaming", ["15.49"], ~w(2026-04-05 2026-05-05 2026-06-05))

    # As between a sync saving it and sorting it
    TestDatabase.query!(
      ctx.app.database,
      "UPDATE transactions SET guessed_category_id = NULL, guessed_from = NULL"
    )

    for page <- ["/", "/bills", "/bills/" <> Path.basename(path), "/transactions", path],
        do: assert(shown(ctx.conn, page) =~ "Streaming", page)
  end
end
