defmodule Spending.SplitsTest do
  @moduledoc "Splitting a Transaction between Categories. Whatever happens to it, its parts come to its amount."
  use SpendingWeb.SyncCase, async: true

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  # Each row's amount and parts, which must come to it.
  defp rows(conn) do
    for row <- conn |> once("/transactions") |> query("#transactions li") do
      parts = for part <- LazyHTML.query(row, ".part"), do: text(part)
      amount = row |> LazyHTML.query("a > .amount") |> text()

      if parts != [] do
        sum =
          for part <- parts, reduce: Decimal.new(0), do: (sum -> Decimal.add(sum, money(part)))

        assert Decimal.equal?(sum, money(amount)), "#{inspect(parts)} for #{amount}"
      end

      {amount, parts}
    end
  end

  defp money(text) do
    [_, amount] = Regex.run(~r/([\d,.]+)$/, text)
    amount |> String.replace(",", "") |> Decimal.new()
  end

  defp paths(conn),
    do:
      for(
        a <- conn |> once("/transactions") |> query("#transactions a"),
        do: a |> LazyHTML.attribute("href") |> hd()
      )

  # Fills in the form as a User does: a row at a time, then all of it. The parts
  # that were there are taken away first.
  defp split(conn, path, parts, more \\ %{}) do
    view = open(conn, path)
    {id, wrap} = form_of(view)
    had = view |> query(".split") |> Enum.count()
    drop = for n <- 0..(had - 1)//1, do: "#{n}"

    if had > 0,
      do: view |> form(id) |> render_change(wrap.(%{"splits_drop" => drop}))

    for n <- 0..(length(parts) - 1)//1 do
      sort = for(i <- 0..(n - 1)//1, do: "#{i}") ++ ["new"]
      view |> form(id) |> render_change(wrap.(%{"splits_sort" => sort}))
    end

    splits =
      for {{category, amount}, n} <- Enum.with_index(parts), into: %{} do
        {"#{n}", %{"category_id" => option(view, category), "amount_text" => amount}}
      end

    fields = if parts == [], do: more, else: Map.put(more, "splits", splits)
    view |> form(id, wrap.(fields)) |> render_submit()
  end

  defp form_of(view) do
    if has_element?(view, "#edit"),
      do: {"#edit", &%{"edit" => &1}},
      else: {"#transaction", &%{"transaction" => %{"edit" => &1}}}
  end

  defp undo(conn), do: conn |> once("/transactions") |> element("#undo") |> render_click()

  defp supermarket(ctx, fields \\ []) do
    id = buy(ctx, "Corner Bistro", [amount: "-80"] ++ fields)
    connect(ctx)
    [path] = paths(ctx.conn)
    groceries = %{"category_id" => option(open(ctx.conn, path), "Groceries")}
    split(ctx.conn, path, [{"Shopping › Clothes", "20"}, {"Gifts", "10.50"}], groceries)
    {id, path}
  end

  @parts ["Groceries $49.50", "Clothes $20.00", "Gifts $10.50"]

  test "one trip is split between Categories, and what is left has its own", ctx do
    {_, path} = supermarket(ctx)
    assert rows(ctx.conn) == [{"−$80.00", @parts}]

    split(ctx.conn, path, [{"Gifts", "30"}])
    assert rows(ctx.conn) == [{"−$80.00", ["Groceries $50.00", "Gifts $30.00"]}]
    undo(ctx.conn)
    assert rows(ctx.conn) == [{"−$80.00", @parts}]

    split(ctx.conn, path, [])
    assert rows(ctx.conn) == [{"−$80.00", []}]
    undo(ctx.conn)
    assert rows(ctx.conn) == [{"−$80.00", @parts}]

    # Saving it as it is is no change.
    once(ctx.conn, path) |> form("#edit") |> render_submit()
    assert rows(ctx.conn) == [{"−$80.00", @parts}]
    refute ctx.conn |> once("/transactions") |> has_element?("#undo")
  end

  test "the form says what is left, and refuses what doesn't fit", ctx do
    {_, path} = supermarket(ctx)
    view = open(ctx.conn, path)
    assert view |> query(".left") |> text() =~ "$49.50"

    html = split(ctx.conn, path, [{"Gifts", "50"}, {"Fun", "30.01"}])
    assert html =~ "come to more than the whole"
    assert split(ctx.conn, path, [{"Gifts", "0"}]) =~ "above zero"
    assert split(ctx.conn, path, [{"Gifts", "-5"}]) =~ "Write an amount like"
    assert split(ctx.conn, path, [{"Gifts", "1.234"}]) =~ "at most 2 decimals"
    assert split(ctx.conn, path, [{"Gifts", ""}]) =~ "Fill this in"
    assert split(ctx.conn, path, [{"Choose a Category", "5"}]) =~ "Choose one from the list"

    for id <- ["nonsense", Ecto.UUID.generate()] do
      splits = %{"0" => %{"category_id" => id, "amount_text" => "5"}}
      view = open(ctx.conn, path)
      assert render_submit(view, "save_edit", %{"edit" => %{"splits" => splits}}) =~ "Choose one"
    end

    assert rows(ctx.conn) == [{"−$80.00", @parts}]
    # All of it may go to parts.
    split(ctx.conn, path, [{"Gifts", "50"}, {"Fun", "30"}])
    assert rows(ctx.conn) == [{"−$80.00", ["Gifts $50.00", "Fun $30.00"]}]
  end

  test "one kept by hand can be split, also while it is added", ctx do
    account = add_account(ctx.conn)
    view = open(ctx.conn, account <> "/transactions/new")
    sort = %{"transaction" => %{"edit" => %{"splits_sort" => ["new"]}}}
    view |> form("#transaction") |> render_change(sort)
    splits = %{"0" => %{"category_id" => option(view, "Gifts"), "amount_text" => "4"}}
    edit = %{"splits" => splits, "category_id" => option(view, "Fun")}
    fields = %{"description" => "Fair", "amount_text" => "3", "edit" => edit}
    html = view |> form("#transaction", transaction: fields) |> render_submit()
    assert html =~ "come to more than the whole"

    fields = %{fields | "amount_text" => "10"}
    view |> form("#transaction", transaction: fields) |> render_submit()
    assert rows(ctx.conn) == [{"−$10.00", ["Fun $6.00", "Gifts $4.00"]}]

    [path] = paths(ctx.conn)
    change = &(ctx.conn |> once(path) |> form("#transaction", transaction: &1) |> render_submit())
    assert change.(%{amount_text: "3"}) =~ "come to more than the whole"
    change.(%{amount_text: "12"})
    assert rows(ctx.conn) == [{"−$12.00", ["Fun $8.00", "Gifts $4.00"]}]
    undo(ctx.conn)
    assert rows(ctx.conn) == [{"−$10.00", ["Fun $6.00", "Gifts $4.00"]}]
  end

  for {how, fields, amount, parts} <- [
        {"under a new id", [], "−$80.00", @parts},
        {"with a tip", [amount: "-90"], "−$90.00", ["Groceries $59.50" | tl(@parts)]},
        {"for less, under its own id", [amount: "-25", id: :same], "−$25.00",
         ["Clothes $20.00", "Gifts $5.00"]}
      ] do
    test "a Pending one that settles #{how} stays split", ctx do
      {id, path} = supermarket(ctx, pending: true)
      sync_now(ctx)
      assert rows(ctx.conn) == [{"−$80.00", @parts}]

      fields = unquote(Macro.escape(fields))
      fields = if fields[:id], do: Keyword.put(fields, :id, id), else: fields
      StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, id, fields)

      for _ <- 1..2 do
        sync_now(ctx)
        assert rows(ctx.conn) == [{unquote(amount), unquote(parts)}]
      end

      assert paths(ctx.conn) == [path]
      # What the form shows then fits.
      ctx.conn |> once(path) |> form("#edit", edit: %{note: "Settled"}) |> render_submit()
      assert rows(ctx.conn) == [{unquote(amount), unquote(parts)}]
      # Undoing keeps what the bank said since.
      undo(ctx.conn)
      assert rows(ctx.conn) == [{unquote(amount), unquote(parts)}]
    end
  end

  test "the split of a possible duplicate goes to the one that stays, and undoing gives it back",
       ctx do
    id = buy(ctx, "Corner Bistro", amount: "-20", pending: true)
    connect(ctx)
    StandInSimpleFIN.settle_transaction(ctx.simplefin, ctx.account, id, amount: "-24")
    buy(ctx, "Corner Bistro", amount: "-20")
    sync_now(ctx)

    [path] =
      for row <- ctx.conn |> once("/transactions") |> query("#transactions li"),
          text(row) =~ "24.00",
          do: row |> LazyHTML.query("a") |> LazyHTML.attribute("href") |> hd()

    split(ctx.conn, path, [{"Gifts", "4"}])
    before = Enum.sort(rows(ctx.conn))
    assert {"−$24.00", ["Restaurants $20.00", "Gifts $4.00"]} in before

    ctx.conn |> once(path) |> element("[phx-click=same]") |> render_click()
    after_it = rows(ctx.conn)
    assert length(after_it) == 2
    assert {"−$24.00", ["Restaurants $20.00", "Gifts $4.00"]} in after_it

    undo(ctx.conn)
    assert Enum.sort(rows(ctx.conn)) == before
  end

  test "a deleted Category's parts move with the rest, also in what can be undone", ctx do
    category = add_category(ctx.conn, name: "Sailing")
    account = add_account(ctx.conn)
    path = add_transaction(ctx.conn, account, amount: "10", category: "Fun")
    split(ctx.conn, path, [{"Gifts", "1"}, {"Sailing", "4"}])
    split(ctx.conn, path, [{"Sailing", "5"}])

    view = open(ctx.conn, category <> "/delete")
    view |> form("#delete", delete: %{to: option(view, "Travel")}) |> render_submit()
    assert rows(ctx.conn) == [{"−$10.00", ["Fun $5.00", "Travel $5.00"]}]
    undo(ctx.conn)
    assert rows(ctx.conn) == [{"−$10.00", ["Fun $5.00", "Gifts $1.00", "Travel $4.00"]}]
  end

  test "a part keeps a Category that its User hid since", ctx do
    {_, path} = supermarket(ctx)
    view = open(ctx.conn, "/categories")
    view |> element(~s(button[aria-label="Hide Gifts"])) |> render_click()
    ctx.conn |> once(path) |> form("#edit", edit: %{note: "Rye"}) |> render_submit()
    assert rows(ctx.conn) == [{"−$80.00", @parts}]
  end
end
