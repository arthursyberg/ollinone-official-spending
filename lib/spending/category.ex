defmodule Spending.Category do
  @moduledoc """
  What a Transaction was for, from the household's one list. One without a
  `parent` can have subcategories; those have none of their own.

  A ready-made one has a lasting `key` and no `name`, so that its name can be
  translated. Always show `name/1`, never the field. `user_id` is who added it:
  nil for a ready-made one, and for one whose User was deleted.

  Get them through `Spending.Categories`.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.User

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  # Drawn and named in SpendingWeb.CategoryIcons.
  @icons ~w(house key wrench lamp basket fork cup bag car fuel parking bus plane bed bolt drop
            wifi phone screen shirt cross pill dumbbell people book paw gift heart star play
            ticket coin briefcase chart bank shield flag dots)

  schema "categories" do
    field :key, :string
    field :name, :string
    # n is the color `c<n>` of docs/look.md.
    field :color, :integer
    field :icon, :string
    # Whether the User it was listed for hid it, or the one it is in
    field :hidden, :boolean, virtual: true, default: false
    belongs_to :parent, __MODULE__
    belongs_to :user, User
    has_many :subcategories, __MODULE__, foreign_key: :parent_id
  end

  def colors, do: 1..7
  def icons, do: @icons

  def changeset(category, params) do
    category
    |> cast(params, [:name, :color, :icon], message: fn field, _ -> choose(field) end)
    |> validate_required([:name], message: gettext("Fill this in"))
    |> validate_required([:color], message: choose(:color))
    |> validate_required([:icon], message: choose(:icon))
    |> validate_length(:name, max: 50, message: gettext("This is too long"))
    |> validate_inclusion(:color, colors(), message: choose(:color))
    |> validate_inclusion(:icon, @icons, message: choose(:icon))
  end

  defp choose(:color), do: gettext("Choose a color")
  defp choose(:icon), do: gettext("Choose an icon")
  defp choose(_), do: gettext("Fill this in")

  @doc "Its name, for a User to read."
  def name(%{key: nil, name: name}), do: name
  def name(%{key: key}), do: ready_made(key)

  @doc "Its name after that of the one it is in, whose `parent` is loaded."
  def full_name(%{parent: %__MODULE__{} = parent} = category),
    do: "#{name(parent)} › #{name(category)}"

  def full_name(category), do: name(category)

  defp ready_made("housing"), do: gettext("Housing")
  defp ready_made("rent_or_mortgage"), do: gettext("Rent or mortgage")
  defp ready_made("home_repairs"), do: gettext("Home repairs")
  defp ready_made("furniture"), do: gettext("Furniture")
  defp ready_made("groceries"), do: gettext("Groceries")
  defp ready_made("gifts"), do: gettext("Gifts")
  defp ready_made("presents"), do: gettext("Presents")
  defp ready_made("charity"), do: gettext("Charity")
  defp ready_made("car"), do: gettext("Car")
  defp ready_made("fuel"), do: gettext("Fuel")
  defp ready_made("parking"), do: gettext("Parking")
  defp ready_made("car_repairs"), do: gettext("Car repairs")
  defp ready_made("eating_out"), do: gettext("Eating out")
  defp ready_made("restaurants"), do: gettext("Restaurants")
  defp ready_made("coffee"), do: gettext("Coffee")
  defp ready_made("takeaway"), do: gettext("Takeaway")
  defp ready_made("utilities"), do: gettext("Utilities")
  defp ready_made("electricity"), do: gettext("Electricity")
  defp ready_made("water"), do: gettext("Water")
  defp ready_made("internet"), do: gettext("Internet")
  defp ready_made("phone"), do: gettext("Phone")
  defp ready_made("public_transport"), do: gettext("Public transport")
  defp ready_made("shopping"), do: gettext("Shopping")
  defp ready_made("clothes"), do: gettext("Clothes")
  defp ready_made("electronics"), do: gettext("Electronics")
  defp ready_made("travel"), do: gettext("Travel")
  defp ready_made("flights"), do: gettext("Flights")
  defp ready_made("hotels"), do: gettext("Hotels")
  defp ready_made("health"), do: gettext("Health")
  defp ready_made("doctor"), do: gettext("Doctor")
  defp ready_made("pharmacy"), do: gettext("Pharmacy")
  defp ready_made("fitness"), do: gettext("Fitness")
  defp ready_made("family"), do: gettext("Family")
  defp ready_made("childcare"), do: gettext("Childcare")
  defp ready_made("school"), do: gettext("School")
  defp ready_made("pets"), do: gettext("Pets")
  defp ready_made("income"), do: gettext("Income")
  defp ready_made("paycheck"), do: gettext("Paycheck")
  defp ready_made("interest"), do: gettext("Interest")
  defp ready_made("fun"), do: gettext("Fun")
  defp ready_made("streaming"), do: gettext("Streaming")
  defp ready_made("events"), do: gettext("Events")
  defp ready_made("books"), do: gettext("Books")
  defp ready_made("hobbies"), do: gettext("Hobbies")
  defp ready_made("fees_and_taxes"), do: gettext("Fees and taxes")
  defp ready_made("bank_fees"), do: gettext("Bank fees")
  defp ready_made("taxes"), do: gettext("Taxes")
  defp ready_made("insurance"), do: gettext("Insurance")
  defp ready_made("other"), do: gettext("Other")
end
