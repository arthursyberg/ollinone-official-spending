defmodule Spending.SharedPrivacyTest do
  @moduledoc "What somebody an Account is shared with sees of it, and what stays its owner's alone."
  use SpendingWeb.SyncCase, async: true

  setup ctx, do: %{ben: sign_in(ctx.app, "ben")}

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp account(conn, name), do: conn |> once("/") |> href("#accounts a", name)
  defp transaction(conn, name), do: conn |> once("/transactions") |> href("#transactions a", name)

  defp href(view, selector, name) do
    view
    |> element(selector, name)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.attribute("href")
    |> hd()
  end

  defp row(conn, name),
    do: conn |> once("/transactions") |> element("#transactions li", name) |> render()

  defp ago(ctx, days),
    do: ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-days)

  test "the bank's real balance and what its owner made of it, but not how", ctx do
    card = StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Card", balance: "-250")
    card = %{ctx | account: card}
    buy(card, "ZQX RING SHOP 0042", amount: "-90")
    buy(card, "Plumbus Emporium", amount: "-8")
    connect(ctx)
    path = account(ctx.conn, "Card")

    choices = %{chosen_name: "Plastic", chosen_kind: "card", group: "For Ben's party"}
    ctx.conn |> once(path <> "/edit") |> form("#account", account: choices) |> render_submit()

    ring = transaction(ctx.conn, "Ring Shop")
    view = open(ctx.conn, ring)

    edit = %{
      name: "Jewels",
      category_id: option(view, "Shopping"),
      tags_text: "party",
      note: "Keep the box"
    }

    view |> form("#edit", edit: edit) |> render_submit()
    unsure = transaction(ctx.conn, "Plumbus")
    assert row(ctx.conn, "Plumbus") =~ "To Review"
    share(ctx.conn, path, "ben")

    assert shown(ctx.ben, path) =~ "$348.00 owed"
    assert shown(ctx.ben, path) =~ "Updated"
    assert shown(ctx.ben, ring) =~ "Keep the box"
    for word <- ["Jewels", "Shopping", "party"], do: assert(shown(ctx.ben, ring) =~ word)

    for page <- ["/", "/transactions", "/review", "/connections", "/rules", path, ring, unsure] do
      # Without its tokens, which may have any letters in them
      html = ctx.ben |> once(page) |> render() |> String.replace(~r/ data-phx-\S+="[^"]*"/, "")

      for secret <- [
            "For Ben",
            "Card<",
            "calls it",
            "ZQX",
            "I owe it",
            "owe it",
            ~s(class="to-review")
          ],
          do:
            refute(html |> String.replace(~r"<nav.*?</nav>"s, "") =~ secret, "#{page}: #{secret}")
    end

    assert shown(ctx.ben, "/review") =~ "There is nothing to review."
    refute ctx.ben |> once(path) |> render() =~ ~s(href="/connections")
  end

  test "a refund says nothing of a purchase that isn't shared", ctx do
    [joint, secret] = for name <- ~w(Joint Secret), do: add_account(ctx.conn, name: name)

    buy = [description: "Zorblax", amount: "40", category: "Gifts", date: ago(ctx, 5)]
    purchase = add_transaction(ctx.conn, secret, buy)

    view = open(ctx.conn, purchase)
    sort = %{"edit" => %{"splits_sort" => ["new"]}}
    view |> form("#transaction") |> render_change(%{"transaction" => sort})
    part = %{category_id: option(view, "Travel"), amount_text: "15"}
    fields = %{edit: %{splits: %{"0" => part}}}
    view |> form("#transaction", transaction: fields) |> render_submit()

    back = [description: "Money back", amount: "39", direction: "credit"]
    refund = add_transaction(ctx.conn, joint, back)
    view = open(ctx.conn, refund)
    view |> form("#refund", refund: %{search: "zorblax"}) |> render_change()
    view |> element("#purchases button") |> render_click()
    share(ctx.conn, joint, "ben")

    assert row(ctx.conn, "Money back") =~ "Gifts"
    assert row(ctx.conn, "Money back") =~ "$14.00"

    for page <- [refund, joint, "/transactions"],
        word <- ["Gifts", "Travel", "14.00", "Zorblax"],
        do: refute(shown(ctx.ben, page) =~ word, "#{page}: #{word}")

    # It still has a Category, and once.
    assert ctx.ben |> once(joint) |> query("#transactions .category") |> Enum.count() == 1
    refute has_element?(open(ctx.ben, refund), "#purchase")

    share(ctx.conn, secret, "ben")
    assert shown(ctx.ben, refund) =~ "Zorblax"
    assert row(ctx.ben, "Money back") =~ "Gifts"
    assert ctx.ben |> once(purchase) |> render() =~ "Paid back by:"
  end

  test "a Transfer says nothing of the other Account until that is shared too", ctx do
    [joint, secret] = for name <- ~w(Joint Secret), do: add_account(ctx.conn, name: name)
    out = add_transaction(ctx.conn, joint, description: "Sent", amount: "9")
    into = [description: "Arrived", amount: "9", direction: "credit"]
    add_transaction(ctx.conn, secret, into)
    assert row(ctx.conn, "Sent") =~ "Moved"
    moved = &(&1 |> once(joint) |> query("[data-total=out-moved] .amount") |> text())

    share(ctx.conn, joint, "ben")
    refute row(ctx.ben, "Sent") =~ "Moved"
    refute shown(ctx.ben, out) =~ "Arrived"
    assert {moved.(ctx.conn), moved.(ctx.ben)} == {"$9.00", "$0.00"}

    share(ctx.conn, secret, "ben")
    assert row(ctx.ben, "Sent") =~ "Moved"
    assert shown(ctx.ben, out) =~ "Arrived"
    # In his totals it moved only once the other Account counts there too.
    assert moved.(ctx.ben) == "$0.00"
    ctx.ben |> once(secret) |> element("button", "Count it in my totals") |> render_click()
    assert moved.(ctx.ben) == "$9.00"
  end

  test "neither one's Rules, choices nor Transfers reach into the other's", ctx do
    [joint, bens] = [add_account(ctx.conn, name: "Joint"), add_account(ctx.ben, name: "Bens")]
    share(ctx.conn, joint, "ben")

    view = open(ctx.ben, "/rules/new")
    view |> form("#rule", rule: %{text: "zorblax", new_name: "Ruled"}) |> render_submit()
    assert render(view) =~ "It matches 0 past Transactions."
    view |> element("#save-new") |> render_click()

    add_transaction(ctx.conn, joint, description: "Zorblax", amount: "3", category: "Travel")
    add_transaction(ctx.ben, bens, description: "Zorblax", amount: "3", direction: "credit")

    [hers, his] = for conn <- [ctx.conn, ctx.ben], do: conn |> once("/transactions") |> render()
    refute hers =~ "Ruled"
    refute his =~ "Moved"
    bens = ctx.ben |> once(bens) |> query("#transactions") |> text()
    refute bens =~ "Travel"
    # What she changed isn't his to undo.
    ctx.conn |> once("/transactions") |> element("button", "Select all shown") |> render_click()
    view = open(ctx.conn, "/transactions")
    view |> element("button", "Select all shown") |> render_click()
    view |> form("#bulk", bulk: %{add_tags: "hers"}) |> render_submit()
    assert has_element?(open(ctx.conn, "/transactions"), "#undo")
    his = ctx.ben |> once("/transactions") |> query("#undo") |> text()
    assert his == "Undo adding Zorblax"
  end

  test "an Account that comes again under another id is still shared, with the same ones", ctx do
    connect(ctx)
    earlier = account(ctx.conn, "Checking")
    share(ctx.conn, earlier, "ben")
    cem = sign_in(ctx.app, "cem")

    view = open(ctx.conn, "/connections")

    ctx.conn
    |> once(href(view, "a.delete", ""))
    |> element("button", "Disconnect")
    |> render_click()

    assert shown(ctx.ben, earlier) =~ "SimpleFIN is disconnected"
    TestClock.advance(ctx.app.clock, minute: 1)
    ctx = %{ctx | account: StandInSimpleFIN.renew_ids(ctx.simplefin, ctx.account, [])}
    connect(ctx)

    new = ctx.conn |> once("/review") |> href("#accounts a", "Checking")
    refute new == earlier
    assert_raise Spending.Access.NotFound, fn -> live(ctx.ben, new) end
    share(ctx.conn, new, "cem")
    page = open(cem, new)
    refute render(page) =~ "This may be an Account"
    ctx.conn |> once(new) |> element("button", "It's the same") |> render_click()

    assert_redirect(page, new)
    assert_raise Spending.Access.NotFound, fn -> live(cem, new) end
    assert_raise Spending.Access.NotFound, fn -> live(cem, earlier) end
    assert shown(ctx.ben, earlier) =~ "ana shares this with you."
  end
end
