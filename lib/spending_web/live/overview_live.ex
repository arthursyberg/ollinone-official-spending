defmodule SpendingWeb.OverviewLive do
  use SpendingWeb, :live_view

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, assign(socket, :page_title, gettext("Overview"))}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:overview} title={gettext("Overview")}>
      <.panel title={gettext("Hello, %{name}", name: @current_user.username)}>
        <p>{gettext("There is no money to show yet.")}</p>
      </.panel>
    </Layouts.app>
    """
  end
end
