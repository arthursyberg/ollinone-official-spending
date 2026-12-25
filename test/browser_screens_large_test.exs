defmodule Spending.BrowserScreensLargeTest do
  use SpendingWeb.ScreensCase

  test("every screen holds up with very much in it", ctx, do: walk(ctx, :large))
end
