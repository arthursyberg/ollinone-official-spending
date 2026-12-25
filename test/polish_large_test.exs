defmodule Spending.PolishLargeTest do
  use SpendingWeb.PolishCase

  test("every text, date and amount is written for the User with very much too", ctx,
    do: walk(ctx, :large)
  )
end
