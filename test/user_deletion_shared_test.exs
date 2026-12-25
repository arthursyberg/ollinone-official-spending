defmodule Spending.UserDeletionSharedTest do
  @moduledoc "What stays of an Account that a deleted User shared, and until when."
  use SpendingWeb.UserDeletionCase, async: true
  alias Spending.Access.{Forbidden, NotFound}

  setup ctx, do: share(ctx.ana, ctx.joint, "ben")

  test "stays as it was, named after a Deleted User, and nobody can change it", ctx do
    watched = open(ctx.ben, ctx.joint)
    assert erase(ctx) == 204
    assert_redirect(watched, ctx.joint)

    assert page(ctx.ben, ctx.joint) =~ "$88.00"
    assert page(ctx.ben, ctx.joint) =~ "Lunch"
    assert page(ctx.ben, ctx.joint) =~ "no longer updates"
    assert page(ctx.ben, ctx.lunch) =~ "Eating out"

    for path <- ["/", "/transactions", ctx.joint, ctx.lunch] do
      assert page(ctx.ben, path) =~ "Deleted user", path
      refute page(ctx.ben, path) =~ "ana", path
    end

    assert ctx.ben |> get("/transactions.csv") |> response(200) =~ "Joint (Deleted user)"

    for path <- ~w(/edit /delete /share /transactions/new),
        do: assert(look(ctx.ben, ctx.joint <> path) == Forbidden)

    Process.flag(:trap_exit, true)

    for {path, event, params} <- [
          {ctx.joint, "owed", %{"owed" => "true"}},
          {ctx.lunch, "delete", %{}},
          {ctx.lunch, "save_edit", %{"edit" => %{"name" => "Taken"}}}
        ] do
      view = open(ctx.ben, path)
      assert {{%Forbidden{}, _}, _} = catch_exit(render_click(view, event, params))
    end

    assert look(ctx.cem, ctx.joint) == NotFound
    # Whoever gets the name isn't its User.
    assert look(sign_in(ctx.app, "ana"), ctx.joint) == NotFound
  end

  test "still counts for who counts it, but nothing more is expected in it", ctx do
    for day <- ~w(2026-03-05 2026-04-05 2026-05-05 2026-06-05),
        do: add_transaction(ctx.ana, ctx.joint, description: "Rent", amount: "20", date: day)

    ctx.ben |> open(ctx.joint) |> element("button", "Count it in my totals") |> render_click()
    net = fn -> ctx.ben |> open("/") |> query("[data-total=net] .amount") |> text() end
    before = net.()
    assert page(ctx.ben, "/bills") =~ "Rent"

    assert erase(ctx) == 204
    assert net.() == before
    assert page(ctx.ben, "/net-worth") =~ "$8.00"
    refute page(ctx.ben, "/bills") =~ "Rent"
    refute page(ctx.ben, "/forecast") =~ "Joint"
  end

  test "keeps its links to what the same ones see, and says nothing of the others", ctx do
    [card, secret] = for name <- ~w(Card Secret), do: add_account(ctx.ana, name: name)
    share(ctx.ana, card, "ben")
    credit = &[description: &1, amount: &2, direction: "credit", date: "2026-06-11"]
    paid = [amount: "40", date: "2026-06-10"]
    sent = add_transaction(ctx.ana, ctx.joint, [description: "Card bill"] ++ paid)
    add_transaction(ctx.ana, card, credit.("Thanks", "40"))
    gift = [description: "Zorblax", amount: "30", date: "2026-06-09", category: "Gifts"]
    add_transaction(ctx.ana, secret, gift)
    back = add_transaction(ctx.ana, ctx.joint, credit.("Money back", "25"))
    view = open(ctx.ana, back)
    view |> form("#refund", refund: %{search: "zorblax"}) |> render_change()
    view |> element("#purchases button") |> render_click()
    assert page(ctx.ana, back) =~ "Zorblax"

    # The panel's last line says whose it is.
    see = fn ->
      for path <- [sent, back],
          do: ctx.ben |> open(path) |> query("#shared p:not(:last-child)") |> text()
    end

    before = see.()
    assert erase(ctx) == 204

    strip = fn texts ->
      Enum.map(texts, &String.replace(&1, ["(ana's)", "(Deleted user)"], ""))
    end

    assert strip.(see.()) == strip.(before)
    assert page(ctx.ben, sent) =~ "Thanks"
    refute page(ctx.ben, back) =~ "Zorblax"
  end

  test "loses its receipts all the same", ctx do
    attach(ctx.ana, ctx.lunch, png())
    assert contents(ctx.ben, ctx.lunch) == [png()]
    assert erase(ctx) == 204
    assert contents(ctx.ben, ctx.lunch) == []
    assert files(ctx.app) == []
  end

  test "goes when the last one removes it", ctx do
    share(ctx.ana, ctx.joint, "cem")
    assert erase(ctx) == 204

    remove = fn conn ->
      conn |> open(ctx.joint) |> element("button", "Remove") |> render_click()
    end

    remove.(ctx.ben)
    assert look(ctx.ben, ctx.joint) == NotFound
    assert page(ctx.cem, ctx.joint) =~ "Lunch"
    remove.(ctx.cem)
    assert TestDatabase.query!(ctx.app.database, "SELECT name FROM accounts") == []
  end

  test "goes when the last one is deleted too, also if both are at once", ctx do
    share(ctx.ana, ctx.joint, "cem")

    assert ["ana", "ben", "cem"]
           |> Task.async_stream(&erase(ctx, &1), timeout: 60_000)
           |> Enum.to_list() == List.duplicate({:ok, 204}, 3)

    assert TestDatabase.query!(ctx.app.database, "SELECT name FROM accounts") == []
  end

  test "goes when the last two remove it at once", ctx do
    share(ctx.ana, ctx.joint, "cem")
    assert erase(ctx) == 204
    views = for conn <- [ctx.ben, ctx.cem], do: open(conn, ctx.joint)

    views
    |> Task.async_stream(&(&1 |> element("button", "Remove") |> render_click()))
    |> Stream.run()

    assert TestDatabase.query!(ctx.app.database, "SELECT name FROM accounts") == []
  end
end
