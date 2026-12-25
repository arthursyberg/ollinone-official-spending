defmodule SpendingWeb.ErrorHTML do
  use SpendingWeb, :html

  def render("404.html", assigns) do
    ~H"""
    <Layouts.message title={gettext("There's nothing here")}>
      {gettext("The page is gone, or it isn't yours to see.")}
      <:action><.button href={~p"/"}>{gettext("Back to Spending")}</.button></:action>
    </Layouts.message>
    """
  end

  def render("403.html", assigns) do
    ~H"""
    <Layouts.message title={gettext("This isn't yours to change")}>
      {gettext("You can see it, but not change or delete it.")}
      <:action><.button href={~p"/"}>{gettext("Back to Spending")}</.button></:action>
    </Layouts.message>
    """
  end

  def render(_template, assigns) do
    ~H"""
    <Layouts.message title={gettext("Something went wrong")}>
      {gettext("Nothing you did is lost. Try again in a moment.")}
      <:action><.button href={~p"/"}>{gettext("Back to Spending")}</.button></:action>
    </Layouts.message>
    """
  end
end
