defmodule Spending.DuplicatesOpenTest do
  @moduledoc "Possible duplicates that something else settles, or that another may not."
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
      [event | _] = Enum.to_list(query(view, "[phx-click=same]"))
      [gone] = LazyHTML.attribute(event, "phx-value-gone")
      [came] = LazyHTML.attribute(event, "phx-value-came")
      say(ctx, :separate)
      # Sent as such, as the window may be up to date by now, without the button.
      view
      |> with_target("#duplicates")
      |> render_click("same", %{"gone" => gone, "came" => came})

      assert query(view, ".duplicate") |> Enum.empty?()
      assert length(rows(ctx.conn)) == 3
    end
  end
end
