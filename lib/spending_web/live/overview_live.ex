defmodule SpendingWeb.OverviewLive do
  use SpendingWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <main>
      <h1>{gettext("Spending")}</h1>
    </main>
    """
  end
end
