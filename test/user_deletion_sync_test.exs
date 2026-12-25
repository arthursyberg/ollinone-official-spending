defmodule Spending.UserDeletionSyncTest do
  @moduledoc "A User deleted while a sync of theirs is under way."
  use SpendingWeb.FullLifeCase, async: true

  defp card(ctx), do: ctx.conn |> once("/") |> query("#accounts a") |> href()
  defp href(links), do: links |> LazyHTML.attribute("href") |> hd()

  defp start_sync(ctx) do
    asked = asked(ctx)
    StandInSimpleFIN.hold(ctx.simplefin)
    view = once(ctx.conn, "/connections")
    id = view |> query("[phx-click=sync]") |> LazyHTML.attribute("phx-value-id") |> hd()
    render_click(view, "sync", %{"id" => id})
    until(fn -> asked(ctx) > asked end)
  end

  # Nothing says when a sync has given up, but no job of it is left running then.
  defp let_it_end(ctx) do
    StandInSimpleFIN.release(ctx.simplefin)
    Process.sleep(300)
  end

  test "saves nothing more, and what others see stays as it was", ctx do
    buy(ctx, "Bakery", amount: "-7", on: ~D[2026-06-14])
    connect(ctx)
    card = card(ctx)
    share(ctx.conn, card, "ben")
    TestClock.advance(ctx.app.clock, minute: 5)
    buy(ctx, "Too late", amount: "-9")
    start_sync(ctx)
    erase(ctx)
    before = {shown(ctx.ben, card), left(ctx)}
    assert elem(before, 0) =~ "Bakery"
    assert elem(before, 0) =~ "at 12:00 PM"

    let_it_end(ctx)
    assert {shown(ctx.ben, card), left(ctx)} == before
    refute shown(ctx.ben, card) =~ "Too late"
    # A day later nothing asks for it either.
    asked = asked(ctx)
    TestClock.advance(ctx.app.clock, day: 1)
    Process.sleep(200)
    assert asked(ctx) == asked
  end

  test "leaves nothing, also of a first one", ctx do
    buy(ctx, "Bakery", amount: "-7")
    StandInSimpleFIN.hold(ctx.simplefin)
    view = open(ctx.conn, "/connections")
    token = StandInSimpleFIN.setup_token(ctx.simplefin)
    view |> form("#connect", connection: %{token: token}) |> render_submit()
    until(fn -> asked(ctx) > 0 end)
    erase(ctx)
    let_it_end(ctx)
    assert left(ctx) == %{}
  end

  # The two once waited for each other, and one of them failed.
  test "while something of theirs is being sorted waits for that", ctx do
    account = add_account(ctx.conn)
    options = ctx.app.database |> Ecto.Repo.Supervisor.parse_url() |> Keyword.delete(:scheme)
    {:ok, other} = Postgrex.start_link(options)

    # Sorting needs every Category, and has the User by then.
    Postgrex.query!(other, "BEGIN", [])
    Postgrex.query!(other, "SELECT id FROM categories FOR UPDATE", [])

    erasing =
      Task.async(fn ->
        until(fn -> waiting(ctx) == 1 end)
        erasing = Task.async(fn -> erase(ctx) end)
        until(fn -> waiting(ctx) == 2 end)
        Postgrex.query!(other, "COMMIT", [])
        Task.await(erasing, 30_000)
      end)

    ctx.conn
    |> once(account <> "/transactions/new")
    |> form("#transaction", transaction: %{description: "Bakery", amount_text: "3"})
    |> render_submit()
    |> assert_redirected_to(account)

    assert Task.await(erasing, 30_000) == :ok
    assert left(ctx) == %{}
  end

  defp assert_redirected_to({:error, {:live_redirect, %{to: to}}}, path), do: assert(to == path)

  defp waiting(ctx) do
    [[count]] =
      TestDatabase.query!(
        ctx.app.database,
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    count
  end
end
