defmodule Spending.BrowserScreensSmallSizesTest do
  use SpendingWeb.ScreensCase

  test("every screen holds up with some of everything in it at every size", ctx,
    do: walk_sizes(ctx, :small)
  )
end
