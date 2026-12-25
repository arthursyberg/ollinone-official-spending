defmodule Spending.DuplicatesTest do
  @moduledoc "Asking whether two Transactions are one, and the answer."
  use SpendingWeb.PendingCase, async: true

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
        ctx.conn |> once("/transactions") |> element("#undo") |> render_click()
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
  end
end
