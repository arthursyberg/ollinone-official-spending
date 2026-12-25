defmodule Spending.NoMatchTest do
  @moduledoc "Purchases that are too different to be one."
  use SpendingWeb.PendingCase, async: true

  describe "a Pending purchase that went away didn't become" do
    for {how, name, amount, later} <- [
          {"one at another shop", "Another Shop", "-20", 0},
          {"one that is too dear", "Corner Bistro", "-45", 0},
          {"one that is cheaper", "Corner Bistro", "-19", 0},
          {"one the other way", "Corner Bistro", "20", 0},
          {"one that is too late", "Corner Bistro", "-20", 30}
        ] do
      test how, ctx do
        connect(ctx)
        id = hold(ctx, "Corner Bistro", "-20")
        sync(ctx)
        work_on(ctx, Enum.find(rows(ctx.conn), & &1.pending).path)
        days(ctx, unquote(later))
        remove(ctx, id)
        buy(ctx, unquote(name), amount: unquote(amount))
        sync(ctx)
        refute Enum.any?(rows(ctx.conn), &(&1.name == "Lunch"))
      end
    end
  end
end
