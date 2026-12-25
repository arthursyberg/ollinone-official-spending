defmodule SpendingWeb.CategoriesLive do
  @moduledoc "The household's Categories, and which ready-made ones this User hides."
  use SpendingWeb, :live_view
  alias Spending.{Access, Categories, Category}

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(page_title: gettext("Categories")) |> load()}

  @impl true
  def handle_event("hide", %{"id" => id}, socket) do
    Categories.hide!(socket.assigns.current_user, id)
    {:noreply, load(socket)}
  end

  def handle_event("show", %{"id" => id}, socket) do
    Categories.show!(socket.assigns.current_user, id)
    {:noreply, load(socket)}
  end

  def refresh(socket), do: load(socket)

  # Those hidden with the one they are in come back with it, so only that one is
  # listed, with what this User may change in it.
  defp load(socket) do
    {hidden, shown} =
      socket.assigns.current_user |> Categories.list() |> Enum.split_with(& &1.hidden)

    hidden_subcategories = for top <- shown, sub <- top.subcategories, sub.hidden, do: sub
    assign(socket, shown: shown, hidden: hidden ++ hidden_subcategories)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:categories} title={gettext("Categories")}>
      <.panel title={gettext("What Transactions can be for")}>
        <:aside>
          <div class="actions">
            <.button navigate={~p"/rules"}>{gettext("Your Rules")}</.button>
            <.button navigate={~p"/categories/new"} data-shortcut="a">{gettext("Add a Category")}</.button>
          </div>
        </:aside>
        <p>
          {gettext("Everyone in the household uses this list. What you hide is hidden only for you.")}
        </p>
        <ul class="categories" id="categories">
          <li :for={top <- @shown} :key={top.id} id={"shown-#{top.id}"}>
            <.row category={top} user={@current_user} />
            <ul :if={Enum.any?(top.subcategories, &(!&1.hidden))}>
              <li
                :for={sub <- top.subcategories}
                :if={!sub.hidden}
                :key={sub.id}
                id={"shown-#{sub.id}"}
              >
                <.row category={sub} user={@current_user} />
              </li>
            </ul>
          </li>
        </ul>
      </.panel>
      <.panel :if={@hidden != []} title={gettext("Hidden from your list")}>
        <ul class="categories" id="hidden">
          <li :for={category <- @hidden} :key={category.id} id={"hidden-#{category.id}"}>
            <.row category={category} user={@current_user} />
            <ul :if={own(category, @current_user) != []}>
              <li :for={sub <- own(category, @current_user)} :key={sub.id} id={"hidden-#{sub.id}"}>
                <.row category={sub} user={@current_user} />
              </li>
            </ul>
          </li>
        </ul>
      </.panel>
    </Layouts.app>
    """
  end

  defp own(%{parent: nil, subcategories: subcategories}, user),
    do: Enum.filter(subcategories, &Access.may_change?(user, &1))

  defp own(_subcategory, _user), do: []

  defp row(assigns) do
    assigns = assign(assigns, :name, Category.name(assigns.category))

    ~H"""
    <div class="row" id={"category-#{@category.id}"} data-category={Category.full_name(@category)}>
      <.category category={@category} />
      <.button
        :if={@category.key && !@category.hidden}
        phx-click="hide"
        phx-value-id={@category.id}
        aria-label={gettext("Hide %{name}", name: @name)}
      >
        {gettext("Hide")}
      </.button>
      <.button
        :if={@category.key && @category.hidden}
        phx-click="show"
        phx-value-id={@category.id}
        aria-label={gettext("Show %{name}", name: @name)}
      >
        {gettext("Show")}
      </.button>
      <.button
        :if={Access.may_change?(@user, @category)}
        navigate={~p"/categories/#{@category}"}
        aria-label={gettext("Change %{name}", name: @name)}
      >
        {gettext("Change")}
      </.button>
    </div>
    """
  end
end
