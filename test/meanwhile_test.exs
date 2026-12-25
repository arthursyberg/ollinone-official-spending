defmodule Spending.MeanwhileTest do
  @moduledoc "Pages hold up when something they show comes or goes while they are read."
  use SpendingWeb.MeanwhileCase

  # The Account is there for whoever it belongs to.
  defp give_to(name) do
    "UPDATE accounts SET user_id = (SELECT id FROM users WHERE username = '#{name}') WHERE name = 'Checking';"
  end

  defp comes(ctx, path) do
    change(ctx, give_to("ben"))
    assert_holds_up(ctx, path, give_to("ana"), give_to("ben"))
  end

  test("the first bill comes while Bills is read", ctx, do: comes(ctx, "/bills"))

  test("the first purchase comes while the Year in Review is read", ctx,
    do: comes(ctx, "/year-in-review")
  )

  test "the Account of a Goal goes while Goals is read", ctx do
    {:ok, view, _} = live(ctx.conn, "/goals/new")
    goal = %{name: "Trip", amount_text: "9000", account_ids: [Path.basename(ctx.checking)]}
    view |> form("#goal", goal: goal) |> render_submit()
    assert_holds_up(ctx, "/goals", give_to("ben"), give_to("ana"))
  end
end
