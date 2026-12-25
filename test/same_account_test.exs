defmodule Spending.SameAccountTest do
  @moduledoc "Asking whether an Account is an earlier one."
  use SpendingWeb.ReconnectCase, async: true
  import SpendingWeb.BudgetCase, only: [add_budget: 4]

  describe "an Account that isn't recognised for certain" do
    # Nothing was bought, so only the name says it.
    defp unsure(ctx, fields \\ []) do
      connect(ctx)
      [{_, earlier}] = accounts(ctx.conn)
      disconnect(ctx)
      ctx = renew(ctx, fields)
      connect(ctx)
      [{_, ^earlier}, {_, new}] = accounts(ctx.conn)
      assert [{_, ^new}] = accounts(ctx.conn, "/review")
      assert shown(ctx.conn, new) =~ "This may be an Account you had here before."
      {ctx, earlier, new}
    end

    defp add_rule(ctx, account, text) do
      view = open(ctx.conn, "/rules/new")
      rule = %{text: text, account_id: Path.basename(account), new_name: "Flowers"}
      view |> form("#rule", rule: rule) |> render_submit()
      view |> element("#save-new") |> render_click()
    end

    test "is kept apart and To Review, until its User says it's the same", ctx do
      {ctx, earlier, new} = unsure(ctx)
      buy(ctx, "Bakery", amount: "-7")
      sync_now(ctx)
      path = transaction(ctx.conn, "Bakery")
      ctx.conn |> open(path) |> form("#edit", edit: %{note: "For Ben"}) |> render_submit()

      add_rule(ctx, new, "Florist")

      search = open(ctx.conn, "/transactions?text=bak&account=#{Path.basename(new)}")
      search |> form("#save-filter", saved: %{name: "Bread"}) |> render_submit()

      budget = add_budget(ctx.conn, [new], %{"Other" => "5"}, rolls: "true")

      view = open(ctx.conn, new)
      view |> element("button", "It's the same") |> render_click()
      assert_redirect(view, earlier, 10_000)
      assert shown(ctx.conn, "/rules") =~ "Florist"
      search = open(ctx.conn, "/transactions")
      search |> element("#filters a", "Bread") |> render_click()
      assert has_element?(search, "#transactions a", "Bakery")

      assert has_element?(
               open(ctx.conn, budget),
               "input[id='account-#{Path.basename(earlier)}'][checked]"
             )

      assert_same(ctx, [{"Checking", earlier}], [{"Bakery", "7.00"}])
      assert ctx.conn |> open(path) |> render() =~ "For Ben"
      assert shown(ctx.conn, earlier) =~ "$93.00"
      assert_raise Spending.Access.NotFound, fn -> live(ctx.conn, new) end
    end

    test "or that it's another, which isn't asked again", ctx do
      {ctx, earlier, new} = unsure(ctx)
      ctx.conn |> open(new) |> element("button", "It's another Account") |> render_click()
      assert_same(ctx, [{"Checking", earlier}, {"Checking", new}], [])
    end

    test "nor is one with another name and the same Transactions", ctx do
      history(ctx)
      {ctx, earlier, new} = unsure(ctx, name: "Everyday")
      ctx.conn |> open(new) |> element("button", "It's the same") |> render_click()
      before = transactions(ctx.conn)
      assert length(before) == 5
      assert_same(ctx, [{"Everyday", earlier}], before)
    end

    test "nor when two earlier ones are alike", ctx do
      StandInSimpleFIN.add_account(ctx.simplefin, ctx.bank, name: "Checking", balance: "5")
      connect(ctx)

      [{_, second}] =
        Enum.filter(accounts(ctx.conn), fn {_, path} -> shown(ctx.conn, path) =~ "$5.00" end)

      disconnect(ctx)
      ctx = renew(ctx)
      # The other one comes under its old id, so that one is out of the question.
      connect(ctx)
      assert length(accounts(ctx.conn)) == 3
      [{_, new}] = accounts(ctx.conn, "/review")
      refute new == second
      [asked] = ctx.conn |> open(new) |> render() |> query("#same li a") |> Enum.to_list()
      refute href_of(asked) == second
    end
  end
end
