defmodule Spending.BrowserScreensEmptyTest do
  use SpendingWeb.ScreensCase

  test("every screen holds up with nothing in it", ctx, do: walk(ctx, :empty))
end
