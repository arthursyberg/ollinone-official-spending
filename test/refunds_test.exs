defmodule Spending.RefundsTest do
  @moduledoc "Refunds: which purchase each pays back, the Category it lowers, and correcting that."
  use SpendingWeb.SyncCase, async: true

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp rows(conn) do
    for row <- conn |> once("/transactions") |> query("#transactions li") do
      parts = for part <- LazyHTML.query(row, ".part"), do: text(part)

      %{
        amount: row |> LazyHTML.query("a > .amount") |> text(),
        categories:
          if(parts == [],
            do: for(c <- LazyHTML.query(row, ".category"), do: text(c)),
            else: parts
          ),
        review: row |> LazyHTML.query(".to-review") |> Enum.any?(),
        path: row |> LazyHTML.query("a") |> LazyHTML.attribute("href") |> hd()
      }
    end
  end

  defp row(conn, amount), do: Enum.find(rows(conn), &(&1.amount == amount))
  defp page(conn, amount), do: row(conn, amount).path

  # What the refund's page says that it pays back, by the amount.
  defp pays_back(conn, refund) do
    case conn |> once(page(conn, refund)) |> query("#purchase .amount") |> Enum.to_list() do
      [amount] -> text(amount)
      [] -> nil
    end
  end

  defp undo(conn), do: conn |> once("/transactions") |> element("#undo") |> render_click()

  defp categorize(conn, amount, category) do
    view = once(conn, page(conn, amount))
    view |> form("#edit", edit: %{category_id: option(view, category)}) |> render_submit()
  end

  # As a User does: finds the purchase and clicks its button.
  defp choose(conn, refund, search) do
    view = once(conn, page(conn, refund))
    view |> form("#refund", refund: %{search: search}) |> render_change()
    view |> element("#purchases button") |> render_click()
  end

  defp purchases(view), do: for(p <- query(view, "#purchases .amount"), do: text(p))

  defp day(ctx, n), do: ctx.app.clock |> TestClock.now() |> DateTime.to_date() |> Date.add(-n)

  test "a refund is linked by itself, and has the Category of its purchase", ctx do
    buy(ctx, "Zorblax Store", amount: "-50", on: day(ctx, 9))
    buy(ctx, "Zorblax Store", amount: "-30", on: day(ctx, 8))
    buy(ctx, "Zorblax Store", amount: "30", on: day(ctx, 2))
    connect(ctx)
    assert pays_back(ctx.conn, "+$30.00") == "−$30.00"

    categorize(ctx.conn, "−$30.00", "Gifts")
    assert %{categories: ["Gifts"], review: false} = row(ctx.conn, "+$30.00")
    # Following the purchase, not what was learned of the shop
    categorize(ctx.conn, "−$50.00", "Fun")
    categorize(ctx.conn, "−$30.00", "Travel")
    assert row(ctx.conn, "+$30.00").categories == ["Travel"]

    # Its User can still choose another.
    categorize(ctx.conn, "+$30.00", "Groceries")
    assert row(ctx.conn, "+$30.00").categories == ["Groceries"]
    assert row(ctx.conn, "−$30.00").categories == ["Travel"]
  end

  test "the purchase shows its refunds and what it really cost", ctx do
    buy(ctx, "Zorblax Store", amount: "-50", on: day(ctx, 9))
    buy(ctx, "Zorblax Store", amount: "12.50", on: day(ctx, 2))
    buy(ctx, "Zorblax Store", amount: "7.50", on: day(ctx, 1))
    connect(ctx)
    view = open(ctx.conn, page(ctx.conn, "−$50.00"))
    assert for(a <- query(view, "#refunds .amount"), do: text(a)) == ["+$7.50", "+$12.50"]
    assert view |> query("#cost") |> text() =~ "$30.00"
  end

  test "what isn't sure, or no refund, is left alone", ctx do
    # Either could be the one.
    buy(ctx, "Zorblax Store", amount: "-50", on: day(ctx, 9))
    buy(ctx, "Zorblax Store", amount: "-40", on: day(ctx, 8))
    buy(ctx, "Zorblax Store", amount: "10", on: day(ctx, 2))
    # More than was paid, before it, and too long after it
    buy(ctx, "Corner Bistro", amount: "-5", on: day(ctx, 9))
    buy(ctx, "Corner Bistro", amount: "6", on: day(ctx, 2))
    buy(ctx, "Quiet Books", amount: "7", on: day(ctx, 9))
    buy(ctx, "Quiet Books", amount: "-7", on: day(ctx, 2))
    buy(ctx, "Old Lamps", amount: "-8", on: day(ctx, 250))
    buy(ctx, "Old Lamps", amount: "8", on: day(ctx, 2))
    # From a person
    buy(ctx, "Venmo", amount: "-9", on: day(ctx, 9))
    buy(ctx, "Venmo", amount: "9", on: day(ctx, 2))
    connect(ctx)

    for credit <- ~w(+$10.00 +$6.00 +$7.00 +$8.00 +$9.00),
        do: assert(pays_back(ctx.conn, credit) == nil, credit)
  end

  test "a guess that a later purchase makes unsure is taken back", ctx do
    buy(ctx, "Zorblax Store", amount: "-50", on: day(ctx, 9))
    buy(ctx, "Zorblax Store", amount: "10", on: day(ctx, 2))
    connect(ctx)
    assert pays_back(ctx.conn, "+$10.00") == "−$50.00"
    buy(ctx, "Zorblax Store", amount: "-40", on: day(ctx, 4))
    sync_now(ctx)
    assert pays_back(ctx.conn, "+$10.00") == nil
  end

  test "no purchase is paid back twice by a guess", ctx do
    buy(ctx, "Zorblax Store", amount: "-30", on: day(ctx, 9))
    buy(ctx, "Zorblax Store", amount: "30", on: day(ctx, 3))
    buy(ctx, "Zorblax Store", amount: "30.00", on: day(ctx, 2))
    connect(ctx)
    [second, first] = for %{amount: "+$30.00", path: path} <- rows(ctx.conn), do: path
    assert ctx.conn |> once(first) |> has_element?("#purchase")
    refute ctx.conn |> once(second) |> has_element?("#purchase")
  end

  test "the link is corrected, taken away, given back to Spending, and all is undone", ctx do
    buy(ctx, "Zorblax Store", amount: "-30", on: day(ctx, 9))
    buy(ctx, "Another Shop", amount: "-45", on: day(ctx, 8))
    buy(ctx, "Zorblax Store", amount: "30", on: day(ctx, 2))
    connect(ctx)
    categorize(ctx.conn, "−$45.00", "Gifts")
    categorize(ctx.conn, "−$30.00", "Fun")

    choose(ctx.conn, "+$30.00", "another")
    assert pays_back(ctx.conn, "+$30.00") == "−$45.00"
    assert row(ctx.conn, "+$30.00").categories == ["Gifts"]
    undo(ctx.conn)
    assert pays_back(ctx.conn, "+$30.00") == "−$30.00"
    choose(ctx.conn, "+$30.00", "45")

    # A sync leaves it.
    sync_now(ctx)
    assert pays_back(ctx.conn, "+$30.00") == "−$45.00"

    view = open(ctx.conn, page(ctx.conn, "+$30.00"))
    view |> element("button", "It doesn't pay this back") |> render_click()
    sync_now(ctx)
    assert pays_back(ctx.conn, "+$30.00") == nil

    view = open(ctx.conn, page(ctx.conn, "+$30.00"))
    assert render(view) =~ "You said that this pays back no purchase"
    view |> element("#refunded button", "Let Spending choose") |> render_click()
    assert pays_back(ctx.conn, "+$30.00") == "−$30.00"
    undo(ctx.conn)
    assert pays_back(ctx.conn, "+$30.00") == nil
  end

  test "purchases with the same name are offered, and any other can be found", ctx do
    for n <- 1..12, do: buy(ctx, "Zorblax Store", amount: "-#{n + 40}", on: day(ctx, n + 2))
    buy(ctx, "Another Shop", amount: "-45.5", on: day(ctx, 8))
    buy(ctx, "Zorblax Store", amount: "10", on: day(ctx, 2))
    connect(ctx)
    view = open(ctx.conn, page(ctx.conn, "+$10.00"))
    assert length(purchases(view)) == 10
    view |> element("#refunded button", "Show more") |> render_click()
    assert length(purchases(view)) == 12
    search = &(view |> form("#refund", refund: %{search: &1}) |> render_change())
    search.("SHOP")
    assert purchases(view) == ["−$45.50"]
    search.("45.50")
    assert purchases(view) == ["−$45.50"]
    assert search.("100%") =~ "There is no such purchase"
  end

  test "a refund of a split purchase goes back to its Categories", ctx do
    buy(ctx, "Zorblax Store", amount: "-80", on: day(ctx, 9))
    buy(ctx, "Zorblax Store", amount: "80", on: day(ctx, 2))
    connect(ctx)
    view = open(ctx.conn, page(ctx.conn, "−$80.00"))
    view |> form("#edit") |> render_change(%{"edit" => %{"splits_sort" => ["new"]}})
    splits = %{"0" => %{category_id: option(view, "Gifts"), amount_text: "30"}}
    fields = %{category_id: option(view, "Fun"), splits: splits}
    view |> form("#edit", edit: fields) |> render_submit()
    assert row(ctx.conn, "−$80.00").categories == ["Fun $50.00", "Gifts $30.00"]
    assert row(ctx.conn, "+$80.00").categories == ["Fun $50.00", "Gifts $30.00"]

    # A smaller one goes to what was left first.
    buy(ctx, "Zorblax Store", amount: "60", on: day(ctx, 1))
    sync_now(ctx)
    choose(ctx.conn, "+$60.00", "80")
    assert row(ctx.conn, "+$60.00").categories == ["Fun $50.00", "Gifts $10.00"]
  end

  test "the link stays when either settles, and when a duplicate becomes the purchase", ctx do
    purchase = buy(ctx, "Corner Bistro", amount: "-20", pending: true)
    refund = buy(ctx, "Another Shop", amount: "15", pending: true)
    connect(ctx)
    choose(ctx.conn, "+$15.00", "bistro")
    settle = &StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, &1, &2)
    settle.(refund, [])
    settle.(purchase, amount: "-24")
    sync_now(ctx)
    assert pays_back(ctx.conn, "+$15.00") == "−$24.00"

    second = buy(ctx, "Corner Bistro", amount: "-30", pending: true)
    sync_now(ctx)
    settle.(second, amount: "-33")
    buy(ctx, "Corner Bistro", amount: "-30")
    sync_now(ctx)
    choose(ctx.conn, "+$15.00", "33")
    view = open(ctx.conn, page(ctx.conn, "−$33.00"))
    view |> element("[phx-click=same]") |> render_click()
    assert pays_back(ctx.conn, "+$15.00") == "−$33.00"
    undo(ctx.conn)
    assert pays_back(ctx.conn, "+$15.00") == "−$33.00"
  end

  test "deleting a purchase, or making it a Credit, leaves its refund on its own", ctx do
    account = add_account(ctx.conn)
    purchase = add_transaction(ctx.conn, account, description: "Lamp", amount: "9")
    fields = [description: "Lamp", amount: "9", direction: "credit"]
    refund = add_transaction(ctx.conn, account, fields)
    linked = fn -> ctx.conn |> once(refund) |> has_element?("#purchase") end
    assert linked.()

    change = &(ctx.conn |> once(purchase) |> form("#transaction", transaction: &1))
    change.(%{direction: "credit"}) |> render_submit()
    refute linked.()
    change.(%{direction: "debit"}) |> render_submit()
    assert linked.()

    view = open(ctx.conn, refund)
    view |> form("#refund", refund: %{search: "lamp"}) |> render_change()
    view |> element("button", "It doesn't pay this back") |> render_click()
    ctx.conn |> once(purchase) |> element("button", "Delete") |> render_click()
    undo(ctx.conn)
    refute linked.()
  end

  test "only a User's own purchases in the same currency can be linked", ctx do
    account = add_account(ctx.conn)
    refund = add_transaction(ctx.conn, account, amount: "9", direction: "credit")
    euros = add_account(ctx.conn, name: "Euros", currency: "EUR")
    other = add_transaction(ctx.conn, euros, description: "Violin", amount: "9")
    ben = sign_in(ctx.app, "ben")
    bens = add_transaction(ben, add_account(ben), description: "Violin", amount: "9")

    view = open(ctx.conn, refund)
    html = view |> form("#refund", refund: %{search: "violin"}) |> render_change()
    assert html =~ "There is no such purchase"

    click =
      &render_click(with_target(&1, "#refunded"), "choose", %{"purchase" => Path.basename(&2)})

    click.(view, other)
    refute ctx.conn |> once(refund) |> has_element?("#purchase")

    Process.flag(:trap_exit, true)
    catch_exit(click.(open(ctx.conn, refund), bens))
    refute ctx.conn |> once(refund) |> has_element?("#purchase")
    refute ben |> once(bens) |> has_element?("#refunds")
  end
end
