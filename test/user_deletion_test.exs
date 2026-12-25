defmodule Spending.UserDeletionTest do
  @moduledoc "What goes when the Hub says that a User was deleted, and what stays for others."
  use SpendingWeb.UserDeletionCase, async: true

  alias Spending.Access.{Forbidden, NotFound}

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
