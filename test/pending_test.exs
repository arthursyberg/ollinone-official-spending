defmodule Spending.PendingTest do
  @moduledoc "What settles a Pending purchase."
  use SpendingWeb.PendingCase, async: true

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

  test "a settled one that the bank gives another id is the same one", ctx do
    id = buy(ctx, "Corner Bistro", amount: "-20")
    connect(ctx)
    work_on(ctx, page(ctx.conn, "Corner Bistro"))
    StandInSimpleFIN.change_transaction(ctx.simplefin, ctx.account, id, id: "other")
    sync(ctx)
    assert_work(ctx, "-$20.00")
    assert length(rows(ctx.conn)) == 1
  end

  test "one that the bank dropped is no longer among those of its Connection", ctx do
    id = hold(ctx, "Corner Bistro", "-20")
    connect(ctx)
    counted = fn -> ctx.conn |> once("/connections") |> element("main") |> render() end
    [before] = Regex.run(~r/(\d+) Transaction/, counted.(), capture: :all_but_first)
    remove(ctx, id)
    sync(ctx)
    [now] = Regex.run(~r/(\d+) Transaction/, counted.(), capture: :all_but_first)
    assert String.to_integer(now) == String.to_integer(before) - 1
  end
end
