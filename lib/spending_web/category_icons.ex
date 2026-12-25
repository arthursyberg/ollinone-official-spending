defmodule SpendingWeb.CategoryIcons do
  @moduledoc "How the icons of `Spending.Category.icons/0` are drawn and named. Show one with `<.icon>`."
  use Phoenix.Component
  use Gettext, backend: SpendingWeb.Gettext

  @paths %{
    "house" => "M4 11l8-7 8 7v9h-5v-6H9v6H4z",
    "key" => "M11 15a4 4 0 1 1-8 0 4 4 0 0 1 8 0zM10 12l9-9M15 7l3 3M18 4l2 2",
    "wrench" => "M20 6l-4 3-2-2 2-4a5 5 0 0 0-6 7l-7 7 4 4 7-7a5 5 0 0 0 6-8z",
    "lamp" => "M8 3h8l4 9H4zM12 12v8M8 20h8",
    "basket" => "M4 10h16l-2 10H6zM8 10l3-6M16 10l-3-6",
    "fork" => "M7 3v18M4 3v5a3 3 0 0 0 6 0V3M17 21V3c-3 1-4 5-4 9h4",
    "cup" => "M4 9h13v6a5 5 0 0 1-5 5H9a5 5 0 0 1-5-5zM17 10h2a2 2 0 0 1 0 5h-2M8 3v3M13 3v3",
    "bag" => "M5 8h14l1 13H4zM8 11V7a4 4 0 0 1 8 0v4",
    "car" => "M3 16v-4l3-6h12l3 6v4zM3 12h18M6 16v2.500M18 16v2.500",
    "fuel" => "M4 21V4h9v17zM3 21h11M4 10h9M13 13h3v4a2 2 0 0 0 4 0V9l-4-4",
    "parking" => "M4 4h16v16H4zM10 17V7h3a3 3 0 0 1 0 6h-3",
    "bus" => "M5 4h14v13H5zM5 11h14M8 17v3M16 17v3M8 14h.01M16 14h.01",
    "plane" => "M10 9V5a2 2 0 0 1 4 0v4l7 5v2l-7-2v4l2 2v1l-4-1-4 1v-1l2-2v-4l-7 2v-2z",
    "bed" => "M3 6v13M3 16h18M21 19v-6a3 3 0 0 0-3-3h-7v6M7 12h.01",
    "bolt" => "M13 3L5 14h6l-1 7 8-11h-6z",
    "drop" => "M12 3c4 5 6 8 6 11a6 6 0 0 1-12 0c0-3 2-6 6-11z",
    "wifi" => "M3 9a13 13 0 0 1 18 0M6.500 13a8 8 0 0 1 11 0M10 16.500a3 3 0 0 1 4 0M12 20h.01",
    "phone" => "M7 3h10v18H7zM11 18h2",
    "screen" => "M3 5h18v11H3zM8 20h8M12 16v4",
    "shirt" => "M8 4L3 7l2 5 2-1v9h10v-9l2 1 2-5-5-3a4 4 0 0 1-8 0z",
    "cross" => "M9 4h6v5h5v6h-5v5H9v-5H4V9h5z",
    "pill" => "M5 12l7-7a5 5 0 0 1 7 7l-7 7a5 5 0 0 1-7-7zM8.500 8.500l7 7",
    "dumbbell" => "M7 6v12M17 6v12M4 9v6M20 9v6M7 12h10",
    "people" =>
      "M12 8a3 3 0 1 1-6 0 3 3 0 0 1 6 0zM3 20v-2a4 4 0 0 1 4-4h4a4 4 0 0 1 4 4v2M16 5a3 3 0 0 1 0 6M18 14a4 4 0 0 1 3 4v2",
    "book" => "M12 6c-2-2-5-2-9-2v14c4 0 7 0 9 2 2-2 5-2 9-2V4c-4 0-7 0-9 2zM12 6v14",
    "paw" => "M12 12c3 0 5 3 5 5s-2 3-5 3-5-1-5-3 2-5 5-5zM5 11v.5M9 6v1M15 6v1M19 11v.5",
    "gift" => "M4 12h16v8H4zM3 8h18v4H3zM12 8v12M12 8c-6 0-5-6 0 0M12 8c6 0 5-6 0 0",
    "heart" => "M12 20l-8-8a5 5 0 0 1 8-6 5 5 0 0 1 8 6z",
    "star" => "M12 3l3 6 6 1-4.500 4.500 1 6.500-5.500-3-5.500 3 1-6.500L3 10l6-1z",
    "play" => "M7 4l13 8-13 8z",
    "ticket" => "M3 6h18v4a2 2 0 0 0 0 4v4H3v-4a2 2 0 0 0 0-4zM14 6v12",
    "coin" =>
      "M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0zM15 9c-1-2-6-2-6 .5S15 12 15 14.500s-5 2.500-6 .5M12 6v12",
    "briefcase" => "M3 8h18v12H3zM9 8V4h6v4M3 13h18",
    "chart" => "M3 17l6-6 4 4 8-9",
    "bank" => "M3 9l9-5 9 5zM5 9v9M12 9v9M19 9v9M3 20h18",
    "shield" => "M12 3l8 3v6c0 5-4 8-8 9-4-1-8-4-8-9V6z",
    "flag" => "M6 21V4h12l-3 4 3 4H6",
    "dots" => "M6 12h.01M12 12h.01M18 12h.01"
  }

  # A missing or spare drawing stops the build.
  true = Enum.sort(Map.keys(@paths)) == Enum.sort(Spending.Category.icons())

  @doc "The drawing itself, as the `d` of an SVG path in a square of 24."
  def path(name), do: Map.fetch!(@paths, name)

  attr :name, :string, required: true

  def paths(assigns) do
    assigns = assign(assigns, :d, path(assigns.name))
    ~H|<path d={@d} stroke-width={@name == "dots" && "3.5"} />|
  end

  @doc "What the icon shows, for who can't see it."
  def label("house"), do: gettext("House")
  def label("key"), do: gettext("Key")
  def label("wrench"), do: gettext("Wrench")
  def label("lamp"), do: gettext("Lamp")
  def label("basket"), do: gettext("Basket")
  def label("fork"), do: gettext("Fork and knife")
  def label("cup"), do: gettext("Cup")
  def label("bag"), do: gettext("Bag")
  def label("car"), do: gettext("Car")
  def label("fuel"), do: gettext("Fuel pump")
  def label("parking"), do: gettext("Parking sign")
  def label("bus"), do: gettext("Bus")
  def label("plane"), do: gettext("Plane")
  def label("bed"), do: gettext("Bed")
  def label("bolt"), do: gettext("Lightning bolt")
  def label("drop"), do: gettext("Drop")
  def label("wifi"), do: gettext("Wireless signal")
  def label("phone"), do: gettext("Phone")
  def label("screen"), do: gettext("Screen")
  def label("shirt"), do: gettext("Shirt")
  def label("cross"), do: gettext("Medical cross")
  def label("pill"), do: gettext("Pill")
  def label("dumbbell"), do: gettext("Dumbbell")
  def label("people"), do: gettext("People")
  def label("book"), do: gettext("Book")
  def label("paw"), do: gettext("Paw")
  def label("gift"), do: gettext("Gift")
  def label("heart"), do: gettext("Heart")
  def label("star"), do: gettext("Star")
  def label("play"), do: gettext("Play button")
  def label("ticket"), do: gettext("Ticket")
  def label("coin"), do: gettext("Coin")
  def label("briefcase"), do: gettext("Briefcase")
  def label("chart"), do: gettext("Rising line")
  def label("bank"), do: gettext("Bank")
  def label("shield"), do: gettext("Shield")
  def label("flag"), do: gettext("Flag")
  def label("dots"), do: gettext("Three dots")
end
