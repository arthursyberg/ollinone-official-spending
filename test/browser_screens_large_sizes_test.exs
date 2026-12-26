defmodule Spending.BrowserScreensLargeSizesTest do
  use SpendingWeb.ScreensCase

  test("every screen holds up with very much in it at every size", ctx,
    do: walk_sizes(ctx, :large)
  )
end
