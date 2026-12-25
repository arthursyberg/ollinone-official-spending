defmodule Spending.BrowserScreensSmallTest do
  use SpendingWeb.ScreensCase

  test("every screen holds up with some of everything in it", ctx, do: walk(ctx, :small))
end
