defmodule Spending.MeanwhileCategoriesTest do
  @moduledoc "Pages hold up when a Category goes while they are read."
  use SpendingWeb.MeanwhileCase
  import SpendingWeb.BudgetCase, only: [add_budget: 3]

  setup ctx, do: %{trips: ctx.conn |> add_category(name: "Trips") |> Path.basename()}

  # With what uses it, which is all there is in that table.
  defp goes(ctx, path, used_in) do
    assert_holds_up(
      ctx,
      path,
      """
      CREATE TABLE uses_gone AS SELECT * FROM #{used_in};
      CREATE TABLE gone AS SELECT * FROM categories WHERE name = 'Trips';
      DELETE FROM #{used_in};
      DELETE FROM categories WHERE name = 'Trips';
      """,
      """
      INSERT INTO categories SELECT * FROM gone;
      INSERT INTO #{used_in} SELECT * FROM uses_gone;
      DROP TABLE gone, uses_gone;
      """
    )
  end

  test "Budgets", ctx do
    add_budget(ctx.conn, [ctx.checking], %{"Trips" => "80"})
    goes(ctx, "/budgets", "budget_limits")
  end

  test "Transactions", ctx do
    path = add_transaction(ctx.conn, ctx.checking, description: "Hotel", amount: "90")
    {:ok, view, _} = live(ctx.conn, path)
    add = %{edit: %{splits_sort: ["new"]}}
    view |> form("#transaction") |> render_change(transaction: add)
    part = %{"0" => %{category_id: ctx.trips, amount_text: "20"}}
    view |> form("#transaction", transaction: %{edit: %{splits: part}}) |> render_submit()
    goes(ctx, "/transactions", "splits")
  end

  test "Rules", ctx do
    {:ok, view, _} = live(ctx.conn, "/rules/new")
    view |> form("#rule") |> render_change(rule: %{splits_sort: ["new"]})
    part = %{"0" => %{category_id: ctx.trips, percent: "20"}}
    view |> form("#rule", rule: %{text: "zorblax", splits: part}) |> render_submit()
    view |> element("#save-new") |> render_click()
    goes(ctx, "/rules", "rule_splits")
  end
end
