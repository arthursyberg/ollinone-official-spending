defmodule SpendingWeb.Today do
  @moduledoc "The date where the User's browser is, which sends its offset when a page connects (`app.js`)."
  alias Phoenix.LiveView

  @doc "For `mount/3` only. Until the page is connected, it is the date in UTC."
  def date(socket) do
    offset =
      case LiveView.connected?(socket) && LiveView.get_connect_params(socket)["utc_offset"] do
        minutes when is_integer(minutes) and minutes in -1440..1440 -> minutes
        _ -> 0
      end

    Spending.Clock.now() |> DateTime.add(offset, :minute) |> DateTime.to_date()
  end
end
