defmodule Spending.MeanwhileCategoriesTest do
  @moduledoc "Pages hold up when a Category goes while they are read."
  use SpendingWeb.MeanwhileCase
  import SpendingWeb.BudgetCase, only: [add_budget: 3]

  test "a Category goes while Budgets is read", ctx do
    add_category(ctx.conn, name: "Trips")
    add_budget(ctx.conn, [ctx.checking], %{"Trips" => "80"})

    assert_holds_up(
      ctx,
      "/budgets",
      """
      CREATE TABLE limits_gone AS SELECT * FROM budget_limits;
      CREATE TABLE gone AS SELECT * FROM categories WHERE name = 'Trips';
      DELETE FROM budget_limits;
      DELETE FROM categories WHERE name = 'Trips';
      """,
      """
      INSERT INTO categories SELECT * FROM gone;
      INSERT INTO budget_limits SELECT * FROM limits_gone;
      DROP TABLE gone, limits_gone;
      """
    )
  end

  test "a Category goes while Transactions are read", ctx do
    id = add_category(ctx.conn, name: "Trips") |> Path.basename()
    path = add_transaction(ctx.conn, ctx.checking, description: "Hotel", amount: "90")
    {:ok, view, _} = live(ctx.conn, path)
    add = %{edit: %{splits_sort: ["new"]}}
    view |> form("#transaction") |> render_change(transaction: add)
    part = %{"0" => %{category_id: id, amount_text: "20"}}
    view |> form("#transaction", transaction: %{edit: %{splits: part}}) |> render_submit()

    assert_holds_up(
      ctx,
      "/transactions",
      """
      CREATE TABLE splits_gone AS SELECT * FROM splits;
      CREATE TABLE gone AS SELECT * FROM categories WHERE name = 'Trips';
      DELETE FROM splits;
      DELETE FROM categories WHERE name = 'Trips';
      """,
      """
      INSERT INTO categories SELECT * FROM gone;
      INSERT INTO splits SELECT * FROM splits_gone;
      DROP TABLE gone, splits_gone;
      """
    )
  end
end
