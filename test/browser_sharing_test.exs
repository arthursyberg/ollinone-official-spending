defmodule Spending.BrowserSharingTest do
  @moduledoc "Sharing an Account, and what the other one sees, in a real browser."
  use SpendingWeb.BrowserCase, async: true

  @own ["ana", "ben", "Joint", "Own", "Lunch", "Tea", "Jun"] ++ ["trip", "With Cem"]

  setup %{conn: conn} = ctx do
    app = start_spending(serve: true)
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    [ana, ben] = for name <- ~w(ana ben), do: SpendingWeb.AppCase.sign_in(app, name)
    joint = add_account(ana, name: "Joint", starting_balance: "100")
    fields = [description: "Lunch", amount: "12", date: "2026-06-10", category: "Eating out"]
    add_transaction(ana, joint, fields)
    own = add_account(ben, name: "Own", starting_balance: "50")
    add_transaction(ben, own, description: "Tea", amount: "2", date: "2026-06-11")
    mode = if(ctx[:dark], do: "dark", else: "light")
    %{app: app, page: browser_sign_in(conn, app, ctx.who), ana: ana, joint: joint, mode: mode}
  end

  defp screen(page, name, mode) do
    page
    |> assert_live()
    |> assert_accessible()
    |> assert_translated(@own)
    |> screenshot("#{name}-#{mode}.png")
  end

  defp owner(%{page: page, mode: mode} = ctx) do
    page
    |> visit(ctx.app.url <> ctx.joint)
    |> assert_live()
    |> click_link("Share")
    |> assert_live()
    |> fill_in("Username of the one to share it with", with: "dora")
    |> click_button("Share")
    |> assert_has(".error", text: "Spending doesn't know anyone of that name.")
    |> screen("share-unknown", mode)
    |> fill_in("Username of the one to share it with", with: "ben")
    |> click_button("Share")
    |> assert_has("#viewers", text: "ben")
    |> screen("share", mode)
    |> click_link("Back")
    |> assert_has("#shared-with", text: "Shared with ben")
    |> screen("shared-by-me", mode)
    |> click_link("Share")
    |> assert_live()
    |> click_button("Stop sharing with ben")
    |> assert_has("[role=status]", text: "ben can't see it any more.")
    |> assert_has("p", text: "Only you.")
  end

  defp viewer(%{page: page, mode: mode} = ctx) do
    share(ctx.ana, ctx.joint, "ben")

    page
    |> click_link("header nav a", "Transactions")
    |> assert_has("#transactions li", count: 2)
    |> screen("shared-list", mode)
    |> click_link("#accounts a", "Joint")
    |> assert_has("#shared", text: "ana shares this with you.")
    |> screen("shared-with-me", mode)
    |> click_button("Count it in my totals")
    |> assert_has("#shared", text: "It counts in your own totals.")
    |> click_link("#transactions a", "Lunch")
    |> assert_has("#shared", text: "Only ana can change this.")
    |> screen("shared-transaction", mode)
    |> click_link("Overview")
    |> assert_has("#net", text: "$14.00")
    |> screen("shared-overview", mode)
    |> tap(fn _ -> stop_sharing(ctx.ana, ctx.joint) end)
    # Without anything done here
    |> refute_has("#accounts a", text: "Joint", timeout: 60_000)
    |> assert_has("#accounts a", text: "Own")
  end

  defp hiding(%{page: page, mode: mode} = ctx) do
    share(ctx.ana, ctx.joint, "ben")

    page
    |> visit(ctx.app.url <> "/transactions")
    |> assert_live()
    |> click_link("#transactions a", "Lunch")
    |> assert_live()
    |> choose("Only you")
    |> screen("hide", mode)
    |> click_button("Save")
    |> assert_has(".hidden-mark", text: "Hidden")
    |> screen("hidden-list", mode)
    |> click_link("#transactions a", "Lunch")
    |> assert_has("#hidden", text: "Only you see this.")
    |> screen("hidden", mode)
  end

  @tag who: "ana"
  test("its owner hides a purchase in it", ctx, do: hiding(ctx))

  @tag :dark
  @tag who: "ana"
  test("its owner hides a purchase, in dark mode", ctx, do: hiding(ctx))

  @tag who: "ana"
  test("its owner shares it and stops", ctx, do: owner(ctx))

  @tag :dark
  @tag who: "ana"
  test("its owner, in dark mode", ctx, do: owner(ctx))

  @tag who: "ben"
  test("somebody it is shared with looks at it until its owner stops", ctx, do: viewer(ctx))

  @tag :dark
  @tag who: "ben"
  test("somebody it is shared with, in dark mode", ctx, do: viewer(ctx))
end
