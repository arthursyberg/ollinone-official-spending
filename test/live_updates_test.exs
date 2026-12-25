defmodule Spending.LiveUpdatesTest do
  @moduledoc "Open pages update by themselves, for each User only by what they can see."
  use SpendingWeb.HiddenCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 3, share_budget: 3]
  import SpendingWeb.ReceiptCase, only: [attach: 3, png: 0]

  @wait 1_000

  defp shows(view, text) do
    until(fn -> render(view) =~ text end)
  rescue
    ExUnit.AssertionError -> flunk("#{page_title(view)} doesn't show #{text}")
  end

  # How often each page was told since `watch/1`
  defp times(watched) do
    settle_updates()

    for {_, %{pid: pid}, _, _} <- watched, uniq: true do
      length(told(pid, []))
    end
  end

  defp told(pid, told) do
    receive do
      {:trace, ^pid, :receive, :updated} -> told(pid, [:updated | told])
    after
      0 -> told
    end
  end

  test "a finished sync shows up on every page, for whoever sees the Account", ctx do
    pages = [
      {"/", "$55.56"},
      {"/transactions", "444.44"},
      {"/reports", "Sofa"},
      {"/year-in-review", "Sofa"},
      {"/net-worth", "$55.56"},
      {ctx.paths["Checking"], "444.44"}
    ]

    open = for conn <- [ctx.conn, ctx.ben], {path, text} <- pages, do: {open(conn, path), text}
    empty = open(ctx.ben, "/transactions?text=sofa")
    assert render(empty) =~ "There are none."

    buy(ctx, "Sofa", amount: "-444.44")
    StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, balance: "55.56")
    sync_now(ctx)

    for {view, text} <- open, do: shows(view, text)
    shows(empty, "Sofa")
  end

  test "what its owner changes shows up, on the page of the Transaction too", ctx do
    path = page(ctx.conn, "Bookshop")
    one = open(ctx.ben, path)
    list = open(ctx.ben, "/transactions")
    view = open(ctx.conn, path)
    edit = %{name: "Novels", note: "For the trip", tags_text: "trip"}
    view |> form("#edit", edit: edit) |> render_submit()
    for text <- ["Novels", "trip"], view <- [one, list], do: shows(view, text)
    shows(one, "For the trip")

    account = open(ctx.ben, ctx.paths["Checking"])
    edit = open(ctx.conn, ctx.paths["Checking"] <> "/edit")
    edit |> form("#account", account: %{chosen_name: "Joint"}) |> render_submit()
    for view <- [account, list], do: shows(view, "Joint")

    cash = add_account(ctx.conn, name: "Cash", starting_balance: "200")
    refute render(list) =~ "Cash"
    share(ctx.conn, cash, "ben")
    shows(list, "Cash")
  end

  test "receipts come and go on the open page of their Transaction, and what is typed there stays",
       ctx do
    path = page(ctx.conn, "Bookshop")
    [own, bens] = for conn <- [ctx.conn, ctx.ben], do: open(conn, path)
    own |> form("#edit", edit: %{note: "Half typed"}) |> render_change()

    attach(ctx.conn, path, png())
    for view <- [own, bens], do: shows(view, "Photo")
    assert render(own) =~ "Half typed"

    ctx.conn |> open(path) |> element("#receipts li button") |> render_click()
    for view <- [own, bens], do: until(fn -> not has_element?(view, "#receipts li") end)
    assert render(own) =~ "Half typed"
  end

  test "nothing Private causes an update, nor what is only in a balance or a Budget", ctx do
    own = add_account(ctx.conn, name: "Pot", starting_balance: "5")
    budget = add_budget(ctx.conn, [own | Map.values(ctx.paths)], %{"Other" => "400"})
    share_budget(ctx.conn, budget, "ben")
    settle_updates()
    open = watch(ctx.ben)
    path = add_transaction(ctx.conn, own, description: "Zorblax", amount: "77")
    view = open(ctx.conn, path)
    view |> form("#transaction", transaction: %{description: "Zorb"}) |> render_submit()
    goal = open(ctx.conn, own <> "/edit")
    goal |> form("#account", account: %{chosen_name: "Pot 2"}) |> render_submit()
    # Its own balance, which has what is Hidden in it
    StandInSimpleFIN.update_account(ctx.simplefin, ctx.account, balance: "123")
    sync_now(ctx)
    sync_now(ctx)
    cem = sign_in(ctx.app, "cem")
    share(ctx.conn, own, "cem")
    stop_sharing(ctx.conn, own)
    assert render(open(cem, "/transactions")) =~ "Connect your banks"
    assert_untold(open)
  end

  # Else the next change that can't be seen is what tells them.
  test "after anything they were told of, what is Hidden still causes none", ctx do
    path = page(ctx.conn, "Bookshop")
    ring(ctx)
    ring = page(ctx.conn, "ZQX Ring Shop")
    hide(ctx, ring)

    changes = [
      fn ->
        ctx.conn |> open(path) |> form("#edit", edit: %{name: "Novels"}) |> render_submit()
      end,
      fn -> attach(ctx.conn, path, png()) end,
      fn -> hide(ctx, path) end,
      fn -> hide(ctx, path, false) end,
      fn ->
        view = open(ctx.conn, ctx.paths["Savings"] <> "/edit")
        view |> form("#account", account: %{chosen_name: "Pig"}) |> render_submit()
      end,
      fn -> change_time_zone(ctx.conn, "Asia/Tokyo") end,
      fn -> stop_sharing(ctx.conn, ctx.paths["Savings"]) end,
      fn -> share(ctx.conn, ctx.paths["Savings"], "ben") end
    ]

    for change <- changes do
      change.()
      settle_updates()
      open = watch(ctx.ben, ["/transactions"])

      ctx.conn
      |> open(ring)
      |> form("#edit", edit: %{note: "#{make_ref() |> inspect}"})
      |> render_submit()

      assert_untold(open)
    end
  end

  test "keeps what is typed, selected and said", ctx do
    view = open(ctx.conn, "/transactions")
    path = page(ctx.conn, "Bookshop")
    view |> element("#bulk") |> render_change(%{ids: [id(path)], bulk: %{name: "Nov"}})
    assert has_element?(view, "#bulk input[name='bulk[name]'][value=Nov]")

    # More than are shown at once, and newer
    for _ <- 1..120, do: buy(ctx, "Kiosk", amount: "-1", on: ~D[2026-06-14])
    sync_now(ctx)
    shows(view, "Kiosk")
    assert has_element?(view, "#select-#{id(path)}[checked]")
    assert has_element?(view, "#bulk input[name='bulk[name]'][value=Nov]")
    view |> element("#bulk") |> render_submit(%{bulk: %{name: "Novels"}})
    assert render(view) =~ "1 Transaction changed."
    sync_now(ctx)
    settle_updates()
    assert render(view) =~ "1 Transaction changed."

    # One that is gone is no longer selected.
    cash = add_account(ctx.conn, name: "Cash")
    lunch = add_transaction(ctx.conn, cash, description: "Lunch", amount: "3")
    shows(view, "Lunch")
    view |> element("#bulk") |> render_change(%{ids: [id(lunch), id(path)]})
    ctx.conn |> open(lunch) |> element("button", "Delete") |> render_click()
    until(fn -> not has_element?(view, "#row-#{id(lunch)}") end)
    assert render(view) =~ "Change 1 Transaction"
  end

  test "a page about what is gone says so", ctx do
    cash = add_account(ctx.conn, name: "Cash")
    view = open(ctx.conn, cash)
    other = open(ctx.conn, cash <> "/delete")
    other |> element("button", "Delete") |> render_click()
    assert_redirect(view, cash)
  end

  @tag config: [updates_wait_ms: @wait]
  test "a burst of changes makes a page load again once", ctx do
    cash = add_account(ctx.conn, name: "Cash")
    share(ctx.conn, cash, "ben")
    settle_updates()
    open = watch(ctx.ben, ["/transactions"])
    from = System.monotonic_time(:millisecond)
    for n <- 1..10, do: add_transaction(ctx.conn, cash, description: "Kiosk #{n}")
    windows = div(System.monotonic_time(:millisecond) - from, @wait) + 1
    times = times(open)
    assert Enum.max(times) in 1..windows
  end
end
