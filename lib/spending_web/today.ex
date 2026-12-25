defmodule SpendingWeb.Today do
  @moduledoc "The date where a page's User is, by their time zone."

  def date(socket), do: Spending.TimeZone.today(socket.assigns.current_user)
end
