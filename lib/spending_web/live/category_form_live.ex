defmodule SpendingWeb.CategoryFormLive do
  @moduledoc "Adds a Category for the whole household, or changes one this User added."
  use SpendingWeb, :live_view
  alias Spending.{Access, Categories, Category}
  alias SpendingWeb.CategoryIcons

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    {title, category} =
      case socket.assigns.live_action do
        :new -> {gettext("Add a Category"), %Category{}}
        :edit -> {gettext("Change a Category"), Access.category!(user, params["id"], :change)}
      end

    {:ok,
     socket
     |> assign(page_title: title, category: category, parents: Categories.parent_choices(user))
     |> put_form(Categories.change(category))}
  end

  @impl true
  def handle_event("change", %{"category" => params}, socket),
    do: {:noreply, put_form(socket, Categories.change(socket.assigns.category, params))}

  def handle_event("save", %{"category" => params}, socket) do
    %{current_user: user, category: category} = socket.assigns

    result =
      if category.id,
        do: Categories.update(user, category.id, params),
        else: Categories.create(user, params)

    case result do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/categories")}
      {:error, changeset} -> {:noreply, put_form(socket, changeset)}
    end
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, id: "category"))

  defp color_name(1), do: gettext("Orange")
  defp color_name(2), do: gettext("Blue")
  defp color_name(3), do: gettext("Pink")
  defp color_name(4), do: gettext("Yellow")
  defp color_name(5), do: gettext("Green")
  defp color_name(6), do: gettext("Purple")
  defp color_name(7), do: gettext("Peach")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:categories} title={@page_title}>
      <.panel title={gettext("A Category for everyone in the household")} class="form">
        <.form for={@form} phx-change="change" phx-submit="save">
          <.input field={@form[:name]} label={gettext("Name")} maxlength="50" autocomplete="off" />
          <.input
            :if={!@category.id}
            field={@form[:parent_id]}
            type="select"
            label={gettext("Inside another Category")}
            options={[{gettext("No, on its own"), ""} | @parents]}
          />
          <.swatches field={@form[:color]} label={gettext("Color")}>
            <:swatch :for={n <- Category.colors()} value={n} label={color_name(n)} color={n} />
          </.swatches>
          <.swatches field={@form[:icon]} label={gettext("Icon")}>
            <:swatch
              :for={icon <- Category.icons()}
              value={icon}
              label={CategoryIcons.label(icon)}
              icon={icon}
            />
          </.swatches>
          <div class="actions">
            <.button type="submit">{if @category.id, do: gettext("Save"), else: gettext("Add")}</.button>
            <.button navigate={~p"/categories"}>{gettext("Cancel")}</.button>
            <.button
              :if={@category.id}
              class="delete"
              navigate={~p"/categories/#{@category}/delete"}
            >
              {gettext("Delete")}
            </.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true

  slot :swatch, required: true do
    attr :value, :any, required: true
    attr :label, :string, required: true
    attr :color, :integer
    attr :icon, :string
  end

  defp swatches(assigns) do
    ~H"""
    <fieldset class="field">
      <legend>{@label}</legend>
      <div class="swatches">
        <label
          :for={swatch <- @swatch}
          title={swatch.label}
          style={swatch[:color] && "background: var(--c#{swatch.color})"}
        >
          <input
            type="radio"
            name={@field.name}
            value={swatch.value}
            checked={to_string(@field.value) == to_string(swatch.value)}
            aria-label={swatch.label}
          />
          <.icon :if={swatch[:icon]} name={swatch.icon} size={22} />
        </label>
      </div>
      <.errors field={@field} />
    </fieldset>
    """
  end
end
