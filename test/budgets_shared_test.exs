defmodule Spending.BudgetsSharedTest do
  @moduledoc "What those see that a Budget is shared with, and what they can't work out."
  use SpendingWeb.BudgetCase, async: true

  setup ctx, do: %{ben: sign_in(ctx.app, "ben"), cid: sign_in(ctx.app, "cid")}

  defp spend(conn, account, amount, category, fields \\ []) do
    add_transaction(
      conn,
      account,
      [amount: amount, category: category, date: "2026-06-10"] ++ fields
    )
  end

  test "they see limits and totals, also of a Private Account, and nothing else", ctx do
    %{conn: ana, ben: ben} = ctx
    private = add_account(ana, name: "Secret stash", starting_balance: "4321")

    path =
      add_budget(ana, [private], %{"Gifts" => "100", "Groceries" => "50"},
        kind: "all",
        rolls: "true"
      )

    bought = spend(ana, private, "30", "Gifts", description: "Necklace")
    spend(ana, private, "2500", "Income", description: "Employer", direction: "credit")
    spend(ana, private, "77", "Fun", description: "Arcade")

    refute shown(ben, "/budgets") =~ "Home"

    assert share_budget(ana, path, "ben") =~ "ben can see it now."
    assert limits(ben) == limits(ana)
    assert limits(ben)["Gifts"] == "$70.00 left, $30.00 of $100.00 spent"
    page = ben |> open("/budgets") |> render()
    assert page =~ "ana&#39;s"

    ids = for path <- [private, bought], do: Path.basename(path)

    # Neither what it covers, nor what came in or has no limit
    for word <- ["stash", "Necklace", "Employer", "Arcade", "Fun", "assign", "2,", "77.00"] ++ ids,
        do: refute(page =~ word, word)

    assert budget(ben) |> LazyHTML.query("a, button, input") |> Enum.count() == 0
    assert rows(ben, "/transactions") == []
    assert shown(ana, "/budgets") =~ "is still to assign"
  end

  test "they can't change it, and for others it isn't there", ctx do
    %{conn: ana, ben: ben, cid: cid} = ctx
    card = add_account(ana)
    path = add_budget(ana, [card], %{"Gifts" => "100"})
    share_budget(ana, path, "ben")

    for page <- [path, path <> "/share"] do
      assert_error_sent(403, fn -> get(ben, page) end)
      assert_error_sent(404, fn -> get(cid, page) end)
    end

    assert_error_sent(404, fn -> get(ana, "/budgets/not-an-id") end)

    # Nor look behind it
    share(ana, card, "ben")
    spend(ana, card, "3", "Gifts")
    assert rows(ben, "/transactions?account=budget:#{Path.basename(path)}") == []
    stop_sharing(ana, card)

    # Nor cover an Account that they don't see, whatever the page offered
    add_account(ben, name: "Bens")
    view = open(ben, "/budgets/new")
    amounts = %{category_id(ben, "Gifts") => "5"}
    params = %{"name" => "Mine", "amounts" => amounts, "account_ids" => [Path.basename(card)]}
    assert render_submit(view, "save", %{"budget" => params}) =~ "Choose at least one Account"
  end

  test "whom it is shared with is checked, and it ends at once", ctx do
    %{conn: ana, ben: ben} = ctx
    path = add_budget(ana, [add_account(ana)], %{"Gifts" => "100"})

    for {name, error} <- [
          {"", "Fill this in"},
          {"ana", "your own username"},
          {"dora", "know anyone of that name"}
        ],
        do: assert(share_budget(ana, path, name) =~ error)

    share_budget(ana, path, " Ben ")
    assert share_budget(ana, path, "ben") =~ "You already share it"
    open = open(ben, "/budgets")
    Process.unlink(open.pid)
    monitor = Process.monitor(open.pid)

    ana |> open(path <> "/share") |> element("button", "Stop sharing") |> render_click()
    assert_receive {:DOWN, ^monitor, _, _, _}, 60_000
    refute shown(ben, "/budgets") =~ "Home"
  end

  test "one over an Account of a third User shows it only to who sees that one too", ctx do
    %{conn: ana, ben: ben, cid: cid} = ctx
    joint = add_account(ana, name: "Joint")
    share(ana, joint, "ben")
    own = add_account(ben, name: "Bens")
    spend(ana, joint, "40", "Groceries")
    spend(ben, own, "5", "Groceries")
    path = add_budget(ben, [joint, own], %{"Groceries" => "100"})
    share_budget(ben, path, "ana")
    share_budget(ben, path, "cid")

    assert limits(ben)["Groceries"] == "$55.00 left, $45.00 of $100.00 spent"
    assert limits(ana) == limits(ben)
    assert limits(cid)["Groceries"] == "$95.00 left, $5.00 of $100.00 spent"

    # Once it is no longer shared with Ben, it counts for nobody.
    stop_sharing(ana, joint)
    for conn <- [ana, ben, cid], do: assert(limits(conn)["Groceries"] =~ "$5.00 of")
  end

  # Ben can add up what he sees in the Shared Account. If the Budget knew more of it, the
  # difference would tell him that there is another Account.
  test "a link to an Account they can't see doesn't show in what it comes to", ctx do
    %{conn: ana, ben: ben} = ctx
    joint = add_account(ana, name: "Joint")
    stash = add_account(ana, name: "Stash")
    share(ana, joint, "ben")
    ben |> open(joint) |> element("button", "Count it in my totals") |> render_click()
    path = add_budget(ana, [joint, stash], %{"Other" => "500", "Gifts" => "500"})
    share_budget(ana, path, "ben")
    add_budget(ben, [joint], %{"Other" => "500", "Gifts" => "500"}, name: "Mine")

    # A Transfer
    spend(ana, joint, "70", "Other", description: "Put away")
    add_transaction(ana, stash, amount: "70", direction: "credit", date: "2026-06-10")
    # A refund in the one of what was bought from the other
    spend(ana, stash, "20", "Gifts", description: "Lamp shop")
    fields = [description: "Money back", amount: "15", direction: "credit", date: "2026-06-11"]
    back = add_transaction(ana, joint, fields)
    view = open(ana, back)
    view |> form("#refund", refund: %{search: "lamp"}) |> render_change()
    view |> element("#purchases li:first-child button") |> render_click()

    assert limits(ana)["Other"] =~ "$0.00 of $500.00 spent"
    assert limits(ana)["Gifts"] =~ "$5.00 of $500.00 spent"
    assert limits(ben, "Mine")["Other"] =~ "$55.00 of $500.00 spent"
    assert limits(ben)["Other"] =~ "$55.00 of $500.00 spent"
    assert limits(ben)["Gifts"] =~ "$20.00 of $500.00 spent"
  end
end
