defmodule Spending.BudgetMonthsTest do
  @moduledoc "What a Budget takes to the next month, and a plan for all the money."
  use SpendingWeb.BudgetCase, async: true

  defp spend(conn, account, amount, category, date \\ "2026-06-10", fields \\ []) do
    fields = [amount: amount, category: category, date: date] ++ fields
    add_transaction(conn, account, fields)
  end

  defp to_assign(conn), do: conn |> budget() |> LazyHTML.query(".to-assign") |> text()

  describe "rolling over" do
    test "what is left, or over, goes on to the next month if that is on", ctx do
      %{conn: conn, app: app} = ctx
      card = add_account(conn)
      limits = %{"Groceries" => "100", "Gifts" => "50"}
      spend(conn, card, "500", "Groceries", "2026-05-20")
      path = add_budget(conn, [card], limits)
      add_budget(conn, [card], limits, name: "Rolls", rolls: "true")
      spend(conn, card, "70", "Groceries")
      spend(conn, card, "65", "Gifts")
      # Nothing from before it was there
      assert limits(conn, "Rolls") == limits(conn)

      TestClock.set(app.clock, ~U[2026-07-05 12:00:00.000000Z])
      spend(conn, card, "10", "Groceries", "2026-07-02")

      assert limits(conn) == %{
               "Groceries" => "$90.00 left, $10.00 of $100.00 spent",
               "Gifts" => "$50.00 left, $0.00 of $50.00 spent"
             }

      assert limits(conn, "Rolls") == %{
               "Groceries" =>
                 "$120.00 left, $10.00 of $130.00 spent, with $30.00 left from before",
               "Gifts" => "$35.00 left, $0.00 of $35.00 spent, less $15.00 that was over before"
             }

      # Over two months, and with what comes late for the first
      TestClock.set(app.clock, ~U[2026-08-05 12:00:00.000000Z])
      spend(conn, card, "5", "Groceries", "2026-06-30")

      assert limits(conn, "Rolls") == %{
               "Groceries" =>
                 "$215.00 left, $0.00 of $215.00 spent, with $115.00 left from before",
               "Gifts" => "$85.00 left, $0.00 of $85.00 spent, with $35.00 left from before"
             }

      # Turned on later, it starts then.
      change_budget(conn, path, [card], limits, rolls: "true")
      assert limits(conn)["Groceries"] == "$100.00 left, $0.00 of $100.00 spent"
      TestClock.set(app.clock, ~U[2026-09-05 12:00:00.000000Z])
      assert limits(conn)["Groceries"] =~ "with $100.00 left from before"
      change_budget(conn, path, [card], limits, rolls: "false")
      assert limits(conn)["Groceries"] == "$100.00 left, $0.00 of $100.00 spent"
    end

    test "each month counts with the amount it had", %{conn: conn, app: app} do
      card = add_account(conn)
      path = add_budget(conn, [card], %{"Groceries" => "100"}, rolls: "true")
      TestClock.set(app.clock, ~U[2026-08-05 12:00:00.000000Z])
      later = %{"Groceries" => "40", "Gifts" => "10"}
      change_budget(conn, path, [card], %{"Groceries" => "300"}, rolls: "true")
      change_budget(conn, path, [card], later, rolls: "true")

      assert limits(conn) == %{
               "Groceries" =>
                 "$240.00 left, $0.00 of $240.00 spent, with $200.00 left from before",
               "Gifts" => "$10.00 left, $0.00 of $10.00 spent"
             }

      TestClock.set(app.clock, ~U[2026-09-05 12:00:00.000000Z])
      assert limits(conn)["Gifts"] =~ "with $10.00 left from before"
      assert limits(conn)["Groceries"] =~ "with $240.00 left from before"
    end
  end

  test "all the money can be assigned instead", %{conn: conn, app: app} do
    bank = add_account(conn)
    limits = %{"Groceries" => "300", "Housing" => "900"}
    path = add_budget(conn, [bank], limits, kind: "all", rolls: "true")
    assert to_assign(conn) == "You assigned $1,200.00 more than there is so far."

    spend(conn, bank, "1500", "Income › Paycheck", "2026-06-01", direction: "credit")
    assert to_assign(conn) == "$300.00 is still to assign."
    # From what is assigned, and from what isn't
    spend(conn, bank, "350", "Groceries")
    assert to_assign(conn) == "$300.00 is still to assign."
    spend(conn, bank, "40", "Fun › Books")
    assert to_assign(conn) == "$260.00 is still to assign."

    change_budget(conn, path, [bank], Map.put(limits, "Travel", "260"),
      kind: "all",
      rolls: "true"
    )

    assert to_assign(conn) == "All your money is assigned."

    # What there is goes on, as the amounts do: $1,110 is left, of which $1,110 is assigned.
    TestClock.set(app.clock, ~U[2026-07-05 12:00:00.000000Z])
    assert to_assign(conn) == "You assigned $1,460.00 more than there is so far."
    assert limits(conn)["Travel"] =~ "$520.00 left"
    assert limits(conn)["Groceries"] =~ "less $50.00 that was over before"

    change_budget(conn, path, [bank], limits, kind: "limits")
    assert to_assign(conn) == ""
  end
end
