defmodule Spending.SavedReportsTest do
  @moduledoc "Reports that are saved, opened again and shared with nobody."
  use SpendingWeb.ReportsCase, async: true

  test "a saved report opens again with the same settings, and is only theirs", ctx do
    view = report(ctx.conn, %{"period" => "month", "merchant" => "Corner Market\nZzyzx"})
    was = bars(view, "by-merchant", "out")
    assert length(was) == 2
    view |> form("#save-report", saved: %{name: "Shops"}) |> render_submit()

    view = report(ctx.conn)
    assert texts(view, "#filters a") == ["Shops"]
    view |> element("#filters a") |> render_click()
    assert bars(view, "by-merchant", "out") == was

    # Its month is another one by then.
    TestClock.advance(ctx.app.clock, day: 30)
    view = report(sign_in(ctx.app, "ana"))
    view |> element("#filters a") |> render_click()
    assert texts(view, ".report") == []
    TestClock.advance(ctx.app.clock, day: -30)

    # It isn't among the saved filters, and a name can be used for both.
    {:ok, transactions, _} = live(ctx.conn, "/transactions")
    assert texts(transactions, "#filters a") == []
    ben = sign_in(ctx.app, "ben")
    assert texts(report(ben), "#filters a") == []

    view = report(ctx.conn)
    view |> element("#filters a") |> render_click()
    view |> element("button", "Delete this report") |> render_click()
    assert texts(view, "#filters a") == []
  end

  test "a saved report with several Accounts and Categories follows what becomes of them", ctx do
    snacks = add_category(ctx.conn, name: "Snacks")
    sweets = add_category(ctx.conn, name: "Sweets")

    add_transaction(ctx.conn, ctx.card,
      description: "Candy",
      amount: "7",
      date: "2026-06-12",
      category: "Snacks"
    )

    view =
      report(ctx.conn, %{
        "category" => Enum.map_join([snacks, sweets], "\n", &Path.basename/1),
        "account" => Enum.map_join([ctx.checking, ctx.card], "\n", &Path.basename/1)
      })

    assert bars(view, "by-category", "out") == [{"Snacks", "−$7.00"}]
    view |> form("#save-report", saved: %{name: "Treats"}) |> render_submit()

    {:ok, delete, _} = live(ctx.conn, snacks <> "/delete")
    delete |> form("#delete", delete: %{to: option(delete, "Fun › Hobbies")}) |> render_submit()
    {:ok, delete, _} = live(ctx.conn, ctx.checking <> "/delete")
    delete |> element("button", "Delete") |> render_click()

    view = report(ctx.conn)
    view |> element("#filters a", "Treats") |> render_click()
    assert bars(view, "by-category", "out") == [{"Fun", "−$7.00"}]

    {:ok, delete, _} = live(ctx.conn, ctx.card <> "/delete")
    delete |> element("button", "Delete") |> render_click()
    assert texts(report(ctx.conn), "#filters a") == []
  end
end
