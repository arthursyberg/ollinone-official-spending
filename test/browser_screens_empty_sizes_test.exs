defmodule Spending.BrowserScreensEmptySizesTest do
  use SpendingWeb.ScreensCase

  test("every screen holds up with nothing in it at every size", ctx, do: walk_sizes(ctx, :empty))
end
