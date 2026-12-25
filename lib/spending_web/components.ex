defmodule SpendingWeb.Components do
  @moduledoc """
  The pieces every screen is built from, in the look of `docs/look.md`. Imported
  everywhere. Their styles, and the color names, are in `assets/css/app.css`.
  """
  use Phoenix.Component

  @doc "A flat block with a thick outline and a hard shadow."
  attr :title, :string, required: true
  attr :rest, :global
  slot :aside, doc: "at the right of the title, such as a total or a link"
  slot :inner_block, required: true

  def panel(assigns) do
    ~H"""
    <section class="panel" {@rest}>
      <header>
        <h2>{@title}</h2>
        {render_slot(@aside)}
      </header>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "A button, or a link that looks like one when it has `href`, `navigate` or `patch`."
  attr :rest, :global,
    include: ~w(href navigate patch method download type name value form disabled)

  slot :inner_block, required: true

  def button(%{rest: rest} = assigns)
      when is_map_key(rest, :href) or is_map_key(rest, :navigate) or is_map_key(rest, :patch) do
    ~H"""
    <.link class="button" {@rest}>{render_slot(@inner_block)}</.link>
    """
  end

  def button(assigns) do
    assigns = assign(assigns, :rest, Map.put_new(assigns.rest, :type, "button"))

    ~H"""
    <button class="button" {@rest}>{render_slot(@inner_block)}</button>
    """
  end

  @doc "A button that shows only an icon. `label` says what it does."
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :rest, :global

  def icon_button(assigns) do
    ~H"""
    <button type="button" class="icon-button" aria-label={@label} title={@label} {@rest}>
      <.icon name={@icon} />
    </button>
    """
  end

  @doc """
  A line icon, hidden from screen readers: words next to it, or a label, say
  what it means. Add one by copying its paths from `docs/look/overview.html`.
  """
  attr :name, :string, required: true
  attr :size, :integer, default: 18

  def icon(assigns) do
    ~H"""
    <svg class="icon" aria-hidden="true" width={@size} height={@size} viewBox="0 0 24 24">
      <.paths name={@name} />
    </svg>
    """
  end

  defp paths(%{name: "home"} = assigns), do: ~H|<path d="M4 11l8-7 8 7v9H4z" />|

  defp paths(%{name: "sun"} = assigns) do
    ~H"""
    <circle cx="12" cy="12" r="4" /><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M5 19l2-2M17 7l2-2" />
    """
  end
end
