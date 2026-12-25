defmodule Spending.RecurringChoicesTest do
  @moduledoc "Correcting and dismissing a Recurring Transaction, which stays that way."
  use SpendingWeb.RecurringCase, async: true

  setup do
    app = start_spending()
    conn = sign_in(app, "ana")
    ctx = %{app: app, conn: conn, account: add_account(conn, name: "Checking")}
    paths = repeat(ctx, "Gym", ["30"], ~w(2026-04-10 2026-05-10 2026-06-10))
    Map.put(ctx, :paths, paths)
  end

  defp correct(conn, name, fields) do
    {:ok, view, _} = live(conn, bill(conn, name).path)
    view |> form("#recurring", recurring: fields) |> render_submit()
    view
  end

  defp click(conn, path, text) do
    {:ok, view, _} = live(conn, path)
    view |> element("button", text) |> render_click()
  end

  test "what was corrected stays, and the rest goes on being found", ctx do
    correct(ctx.conn, "Gym", name: "Climbing hall", amount_text: "35")
    assert %{amount: "−$35.00", yearly: "$420.00"} = bill(ctx.conn, "Climbing hall")

    TestClock.advance(ctx.app.clock, day: 30)
    repeat(ctx, "Gym", ["31"], ["2026-07-12"])

    assert %{amount: "−$35.00", next: "Aug 10, 2026", every: "Every month"} =
             bill(ctx.conn, "Climbing hall")

    click(ctx.conn, bill(ctx.conn, "Climbing hall").path, "Undo my corrections")
    assert %{amount: "−$31.00"} = bill(ctx.conn, "Gym")
  end

  test "how often it comes and when next stay too, even if it can't be found any more", ctx do
    correct(ctx.conn, "Gym", cadence: "quarterly", date: "2026-08-20")

    assert %{next: "Aug 20, 2026", every: "Every three months", yearly: "$120.00"} =
             bill(ctx.conn, "Gym")

    TestClock.advance(ctx.app.clock, day: 68)
    repeat(ctx, "Gym", ["30"], ["2026-08-21"])
    assert %{next: "Nov 20, 2026", every: "Every three months"} = bill(ctx.conn, "Gym")
    TestClock.advance(ctx.app.clock, day: 92)
    repeat(ctx, "Gym", ["30"], ["2026-11-19"])
    assert %{next: "Feb 20, 2027", every: "Every three months"} = bill(ctx.conn, "Gym")
  end

  test "what makes no sense is refused", ctx do
    view = correct(ctx.conn, "Gym", name: "", amount_text: "0", date: "2026-06-01")
    html = render(view)
    assert html =~ "Fill this in"
    assert html =~ "Write an amount above zero"
    assert html =~ "Choose today or a day still to come"
    assert %{amount: "−$30.00", next: "Jul 10, 2026"} = bill(ctx.conn, "Gym")
  end

  test "a dismissed one stays away, also after it stopped for a while, until it is brought back",
       ctx do
    click(ctx.conn, bill(ctx.conn, "Gym").path, "Not recurring")
    assert bills(ctx.conn) == []
    assert shown(ctx.conn, "/recurring") =~ "Not recurring, as you said"

    TestClock.advance(ctx.app.clock, day: 30)
    repeat(ctx, "Gym", ["30"], ["2026-07-10"])
    assert bills(ctx.conn) == []

    TestClock.advance(ctx.app.clock, day: 200)
    days = ~w(2026-11-20 2026-12-20 2027-01-20)
    [path | _] = repeat(ctx, "Gym", ["30"], days)
    assert bills(ctx.conn) == []

    click(ctx.conn, String.replace(path, "transactions", "recurring"), "Bring it back")
    assert %{next: "Feb 20, 2027"} = bill(ctx.conn, "Gym")
  end

  test "its page has the Transactions it was found from", ctx do
    page = shown(ctx.conn, bill(ctx.conn, "Gym").path)
    for day <- ["Apr 10, 2026", "May 10, 2026", "Jun 10, 2026"], do: assert(page =~ day)
    other = add_transaction(ctx.conn, ctx.account, description: "Shoes", amount: "80")
    path = String.replace(other, "transactions", "recurring")
    assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, path) end
  end
end
