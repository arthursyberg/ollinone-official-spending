defmodule Spending.SaveSpeedTest do
  @moduledoc "Saving one Transaction among ten years of them."
  use SpendingWeb.SpeedCase, async: true

  # With the page that comes after it, it takes about seven times the work it is compared
  # with. It took over twenty when each link and Hidden one was looked for among all.
  @most 15

  test "stays quick", %{ana: ana, accounts: [account | _]} = ctx do
    path = add_transaction(ana, account, description: "Kiosk")

    save = fn ->
      {:ok, view, _} = live(ana, path)
      note = "Note #{System.unique_integer([:positive])}"

      view
      |> form("#transaction", transaction: %{edit: %{note: note}})
      |> render_submit()
      |> follow_redirect(ana)
    end

    assert quick?(ctx.app, @most, save)
  end
end
