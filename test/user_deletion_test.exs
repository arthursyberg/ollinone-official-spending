defmodule Spending.UserDeletionTest do
  @moduledoc "What goes when the Hub says that a User was deleted, and what stays for others."
  use SpendingWeb.BudgetCase, async: true

  import SpendingWeb.ReceiptCase,
    only: [attach: 3, attach: 4, contents: 2, files: 1, png: 0, png: 1]

  alias Spending.Access.{Forbidden, NotFound}

  setup ctx do
    [ben, cem] = for name <- ~w(ben cem), do: sign_in(ctx.app, name)
    joint = add_account(ctx.conn, name: "Joint", starting_balance: "100")
    fields = [description: "Lunch", amount: "12", date: "2026-06-10", category: "Eating out"]
    lunch = add_transaction(ctx.conn, joint, fields)
    Map.merge(ctx, %{ana: ctx.conn, ben: ben, cem: cem, joint: joint, lunch: lunch})
  end

  defp erase(ctx, name \\ "ana") do
    sub = StandInHub.sub(ctx.app.hub, name)
    StandInHub.delete_user(ctx.app.hub, sub)
    send_notice(ctx.app, %{subject: sub}).status
  end

  # What a page answers, or the error that becomes its answer
  defp look(conn, path) do
    get(conn, path).status
  rescue
    error in [NotFound, Forbidden] -> error.__struct__
  end

  defp page(conn, path), do: conn |> open(path) |> query("main") |> text()

  test "everything of theirs goes, and a repeated Notice succeeds", ctx do
    attach(ctx.ana, ctx.lunch, png())
    bens = add_account(ctx.ben, name: "Bens")
    theirs = add_transaction(ctx.ben, bens, description: "Tea")
    attach(ctx.ben, theirs, png("ben"))
    page = open(ctx.ana, ctx.joint)
    sub = StandInHub.sub(ctx.app.hub, "ana")

    assert erase(ctx) == 204
    assert files(ctx.app) == [png("ben")]
    assert_redirect(page, ctx.joint)
    # Her session is gone, so the Hub is asked who this is.
    assert get(ctx.ana, ctx.joint).status == 302

    assert send_notice(ctx.app, %{subject: sub}).status == 204
    assert contents(ctx.ben, theirs) == [png("ben")]
    # The name can go to somebody else, who has nothing.
    ana = sign_in(ctx.app, "ana")
    refute page(ana, "/") =~ "Joint"
    assert look(ana, ctx.joint) == NotFound
  end

  test("someone who never opened Spending has nothing to erase", ctx,
    do: assert(send_notice(ctx.app, %{subject: "never"}).status == 204)
  )

  test "a Notice that says of nobody is refused", ctx do
    for subject <- ["", 42, nil],
        do: assert(send_notice(ctx.app, %{subject: subject}).status == 400)

    assert page(ctx.ana, ctx.joint) =~ "Lunch"
  end

  describe "an Account they shared" do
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
      back = add_transaction(ctx.ana, ctx.joint, credit.("Money back", "30"))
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

  test "what others shared with them no longer is", ctx do
    share(ctx.ana, ctx.joint, "ben")
    bens = add_account(ctx.ben, name: "Bens")
    share(ctx.ben, bens, "ana")
    budget = add_budget(ctx.ben, [bens], %{"Groceries" => "20"})
    share_budget(ctx.ben, budget, "ana")
    hers = add_budget(ctx.ana, [ctx.joint], %{"Eating out" => "20"}, name: "Hers")
    share_budget(ctx.ana, hers, "ben")
    assert page(ctx.ben, "/budgets") =~ "Hers"
    watched = open(ctx.ben, bens)
    assert render(watched) =~ "Shared with ana"

    assert erase(ctx) == 204
    assert_redirect(watched, bens)
    refute page(ctx.ben, bens) =~ "Shared with"
    assert page(ctx.ben, bens <> "/share") =~ "Only you."
    refute page(ctx.ben, "/budgets") =~ "Hers"
    refute page(ctx.ben, budget <> "/share") =~ "ana"
  end

  test "anyone may manage the Categories they added", ctx do
    category = add_category(ctx.ana, name: "Climbing")
    add_transaction(ctx.ben, add_account(ctx.ben), description: "Rope", category: "Climbing")
    assert look(ctx.cem, category) == Forbidden
    assert erase(ctx) == 204

    fields = %{name: "Bouldering"}
    ctx.cem |> open(category) |> form("#category", category: fields) |> render_submit()
    assert page(ctx.ben, "/transactions") =~ "Bouldering"
    assert look(ctx.ben, category <> "/delete") == 200
  end

  describe "a Notice is confirmed only once all is done:" do
    test "not without the database", ctx do
      stop_spending(ctx.app)
      config = [starting_wait_ms: 50]
      app = start_spending(hub: ctx.app.hub, database: :unreachable, config: config)
      assert send_notice(app, %{subject: "1"}).status == 503
    end

    test "not while a file is left", ctx do
      attach(ctx.ana, ctx.lunch, png())
      File.chmod!(ctx.app.receipts, 0o500)
      assert erase(ctx) == 503
      # What the database had is gone all the same.
      assert look(sign_in(ctx.app, "ana"), ctx.joint) == NotFound
      assert files(ctx.app) == [png()]
      sub = StandInHub.sub(ctx.app.hub, "ben")
      File.chmod!(ctx.app.receipts, 0o700)
      assert send_notice(ctx.app, %{subject: sub}).status == 204
      assert files(ctx.app) == []
    end

    test "each of several at once", ctx do
      attach(ctx.ana, ctx.lunch, png())
      share(ctx.ana, ctx.joint, "ben")
      sub = StandInHub.sub(ctx.app.hub, "ana")

      answers =
        1..4
        |> Task.async_stream(
          fn _ -> {send_notice(ctx.app, %{subject: sub}).status, files(ctx.app)} end,
          timeout: 60_000
        )
        |> Enum.to_list()

      assert answers == List.duplicate({:ok, {204, []}}, 4)
      assert page(ctx.ben, ctx.joint) =~ "$88.00"
    end
  end
end
