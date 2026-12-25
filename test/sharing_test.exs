defmodule Spending.SharingTest do
  @moduledoc "Sharing an Account with named Users, who can look at it, and stopping that."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    [ana, ben, cem] = for name <- ~w(ana ben cem), do: sign_in(app, name)
    account = add_account(ana, name: "Joint", starting_balance: "100")
    lunch = add_transaction(ana, account, description: "Lunch", amount: "12", date: "2026-06-10")
    add_account(ana, name: "Secret wallet", starting_balance: "7")
    %{app: app, ana: ana, ben: ben, cem: cem, account: account, lunch: lunch}
  end

  defp open(conn, path) do
    {:ok, view, _} = live(conn, path)
    view
  end

  defp query(view, selector),
    do: view |> render() |> LazyHTML.from_document() |> LazyHTML.query(selector)

  defp text(html), do: html |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  defp shown(conn, path), do: conn |> once(path) |> query("main") |> text()
  defp net(conn, path), do: conn |> once(path) |> query("[data-total=net] .amount") |> text()

  defp try_share(ctx, username) do
    view = open(ctx.ana, ctx.account <> "/share")
    view |> form("#share", share: %{username: username}) |> render_submit()
    view
  end

  defp stop(ctx) do
    view = open(ctx.ana, ctx.account <> "/share")
    view |> element("#viewers button") |> render_click()
    view
  end

  defp status(conn, path) do
    get(conn, path).status
  rescue
    error -> Plug.Exception.status(error)
  end

  describe "sharing" do
    test "is a step of its own, by username, and only that one sees the Account", ctx do
      view = open(ctx.ana, "/accounts/new")
      refute render(view) =~ "Share"
      assert shown(ctx.ana, ctx.account <> "/share") =~ "Only you."

      # As a phone may write it
      view = try_share(ctx, " Ben ")
      assert view |> query("#viewers li") |> text() =~ "ben"
      assert shown(ctx.ana, ctx.account) =~ "Shared with ben"

      for path <- ["/", "/transactions", ctx.account] do
        assert shown(ctx.ben, path) =~ "Joint"
        assert shown(ctx.ben, path) =~ "$88.00"
        assert shown(ctx.ben, path) =~ "ana"
        refute shown(ctx.ben, path) =~ "Secret wallet"
      end

      assert shown(ctx.ben, "/") =~ "Shared with you"
      assert shown(ctx.ben, "/transactions") =~ "Joint (ana's)"
      assert shown(ctx.ben, ctx.account) =~ "Lunch"

      for path <- [ctx.account, ctx.lunch, ctx.account <> "/share"],
          do: assert(status(ctx.cem, path) == 404, path)

      refute shown(ctx.cem, "/transactions") =~ "Joint"
    end

    test "says what is wrong with a username, and shares nothing", ctx do
      assert ctx |> try_share("dora") |> render() =~
               "Spending doesn&#39;t know anyone of that name"

      assert ctx |> try_share(" ") |> render() =~ "Fill this in"
      assert ctx |> try_share("ana") |> render() =~ "This is your own username."
      assert shown(ctx.ana, ctx.account <> "/share") =~ "Only you."
      try_share(ctx, "ben")
      view = try_share(ctx, "ben")
      assert render(view) =~ "You already share it with them."
      assert view |> query("#viewers li") |> Enum.count() == 1

      # Once she has opened Spending, she can be found.
      dora = sign_in(ctx.app, "dora")
      try_share(ctx, "dora")
      assert status(dora, ctx.account) == 200
    end

    test "goes to whoever has the username now, not who had it before", ctx do
      StandInHub.rename_user(ctx.app.hub, StandInHub.sub(ctx.app.hub, "ben"), "benjamin")
      TestClock.advance(ctx.app.clock, minute: 1)
      StandInHub.add_user(ctx.app.hub, "ben")
      new = sign_in(ctx.app, "ben")
      try_share(ctx, "ben")
      assert status(new, ctx.account) == 200
      assert status(ctx.ben, ctx.account) == 404
    end
  end

  describe "someone it is shared with" do
    setup ctx, do: share(ctx.ana, ctx.account, "ben")

    test "gets 403 for what would change it", ctx do
      for path <- ["/edit", "/delete", "/share", "/transactions/new"] do
        path = ctx.account <> path
        assert status(ctx.ben, path) == 403, path
      end

      assert {403, _, html} =
               assert_error_sent(403, fn -> get(ctx.ben, ctx.account <> "/edit") end)

      assert html =~ "This isn&#39;t yours to change"
    end

    test "is offered no change, and gets an error for one all the same", ctx do
      Process.flag(:trap_exit, true)
      own = add_account(ctx.ben, name: "Own", starting_balance: "0")
      add_transaction(ctx.ben, own, description: "Tea", amount: "2")
      id = Path.basename(ctx.lunch)

      for path <- [ctx.account, ctx.lunch, "/transactions"] do
        view = open(ctx.ben, path)
        refute has_element?(view, "input[value='#{id}']")
        refute has_element?(view, "a[href^='#{ctx.account}/']")
        refute has_element?(view, "form#transaction, form#edit")
      end

      # Selecting all takes only his own.
      view = open(ctx.ben, "/transactions")
      view |> element("button", "Select all shown") |> render_click()
      assert view |> query("legend") |> text() =~ "Change 1 Transaction"

      fields = %{"amount_text" => "1", "description" => "Taken", "direction" => "debit"}

      for {path, event, params} <- [
            {ctx.account, "owed", %{"owed" => "true"}},
            {ctx.account, "same", %{"id" => Path.basename(own)}},
            {ctx.account, "apart", %{}},
            {ctx.lunch, "delete", %{}},
            {ctx.lunch, "save", %{"transaction" => Map.put(fields, "date", "2026-06-10")}},
            {ctx.lunch, "save_edit", %{"edit" => %{"name" => "Taken", "all" => "true"}}}
          ] do
        view = open(ctx.ben, path)

        assert {{%Spending.Access.Forbidden{}, _}, _} =
                 catch_exit(render_click(view, event, params)),
               event
      end

      for event <- ["save", "confirm"] do
        view = open(ctx.ben, "/transactions")
        list = element(view, "#bulk")
        render_change(list, %{"ids" => [id]})

        assert {{%Spending.Access.Forbidden{}, _}, _} =
                 catch_exit(
                   if event == "save",
                     do: render_submit(list, %{"bulk" => %{"name" => "Taken"}}),
                     else: view |> with_target(".transactions") |> render_click("confirm", %{})
                 )
      end

      assert shown(ctx.ana, ctx.account) =~ "Lunch"
      assert shown(ctx.ana, ctx.account) =~ "$88.00"
    end

    test "can't link it to their own, nor make a Rule for it", ctx do
      Process.flag(:trap_exit, true)
      own = add_account(ctx.ben, name: "Own", starting_balance: "0")
      add_account(ctx.ben, name: "Other", starting_balance: "0")
      fields = [description: "Payback", amount: "12", direction: "credit", date: "2026-06-11"]
      credit = add_transaction(ctx.ben, own, fields)
      view = open(ctx.ben, credit)
      # Nothing was guessed, and his search doesn't find it.
      refute has_element?(view, "#purchase, #other-side")

      for {form, name} <- [{"#refund", :refund}, {"#transfer", :transfer}] do
        assert view |> form(form, %{name => %{search: "lunch"}}) |> render_change() =~
                 "There is no such"
      end

      for {target, event, params} <- [
            {"#refunded", "choose", %{"purchase" => Path.basename(ctx.lunch)}},
            {"#transferred", "link", %{"other" => Path.basename(ctx.lunch)}}
          ] do
        view = ctx.ben |> once(credit) |> with_target(target)

        assert {{%Spending.Access.Forbidden{}, _}, _} =
                 catch_exit(render_click(view, event, params))
      end

      view = open(ctx.ben, "/rules/new")
      refute view |> query("#rule") |> text() =~ "Joint"
      assert view |> query("#rule") |> text() =~ "Other"

      rule = %{"account_id" => Path.basename(ctx.account), "new_name" => "Taken"}

      assert {{%Spending.Access.Forbidden{}, _}, _} =
               catch_exit(render_submit(view, "preview", %{"rule" => rule}))
    end

    test "has it in their own totals only once they say so", ctx do
      own = add_account(ctx.ben, name: "Own", starting_balance: "0")
      add_transaction(ctx.ben, own, description: "Tea", amount: "2", date: "2026-06-11")
      assert net(ctx.ben, "/") == "−$2.00"
      # Its own page has its own.
      assert net(ctx.ben, ctx.account) == "−$12.00"

      behind = fn ->
        view = open(ctx.ben, "/")
        [path] = view |> query("[data-total=net]") |> LazyHTML.attribute("href")
        ctx.ben |> once(path) |> query("#transactions") |> text()
      end

      refute behind.() =~ "Lunch"
      view = open(ctx.ben, ctx.account)
      assert render(view) =~ "It doesn&#39;t count in your own totals."
      view |> element("button", "Count it in my totals") |> render_click()
      assert net(ctx.ben, "/") == "−$14.00"
      assert behind.() =~ "Lunch"
      # Which is nobody else's business.
      assert net(ctx.ana, "/") == "−$12.00"
      view |> element("button", "Leave it out of my totals") |> render_click()
      assert net(ctx.ben, "/") == "−$2.00"
    end

    test "can remove it, until its owner shares it again", ctx do
      view = open(ctx.ben, ctx.account)
      other = open(ctx.ben, "/transactions")
      view |> element("button", "Remove") |> render_click()
      assert_redirect(view, "/transactions")
      assert_redirect(other, "/transactions")
      assert status(ctx.ben, ctx.account) == 404
      refute shown(ctx.ben, "/") =~ "Joint"
      assert shown(ctx.ana, ctx.account <> "/share") =~ "Only you."
      share(ctx.ana, ctx.account, "ben")
      assert status(ctx.ben, ctx.account) == 200
    end

    test "can't count or remove what is their own", ctx do
      Process.flag(:trap_exit, true)

      for {event, params} <- [{"count", %{"counted" => "false"}}, {"remove", %{}}] do
        view = open(ctx.ana, ctx.account)

        assert {{%Spending.Access.Forbidden{}, _}, _} =
                 catch_exit(render_click(view, event, params))
      end

      assert net(ctx.ana, "/") == "−$12.00"
    end

    test "sees nothing any more as soon as its owner stops", ctx do
      pages = for path <- ["/", ctx.account, ctx.lunch], do: {path, open(ctx.ben, path)}
      assert ctx |> stop() |> render() =~ "ben can&#39;t see it any more."
      for {path, view} <- pages, do: assert_redirect(view, path)
      for path <- [ctx.account, ctx.lunch], do: assert(status(ctx.ben, path) == 404)
      for path <- ["/", "/transactions"], do: refute(shown(ctx.ben, path) =~ "Joint")
      behind = "/transactions?from=2026-06-01&to=2026-06-30&account=#{Path.basename(ctx.account)}"
      assert status(ctx.ben, behind) == 404
    end

    test "sees nothing any more once its owner deletes it", ctx do
      view = open(ctx.ben, ctx.account)
      ctx.ana |> once(ctx.account <> "/delete") |> element("button", "Delete") |> render_click()
      assert_redirect(view, ctx.account)
      assert status(ctx.ben, ctx.account) == 404
    end
  end
end
