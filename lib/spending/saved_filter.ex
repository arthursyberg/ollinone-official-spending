defmodule Spending.SavedFilter do
  @moduledoc """
  A search that a User gave a name, to open again on its `page`: that of Transactions
  or that of reports, where it is called a report. Only they ever see it.

  `settings` are the fields of the search as `SpendingWeb.Selection` has them in an
  address, but for the Account and the Category, which may become another one or go.
  `address/1` has them all. Where there are several, they are in `settings` after all,
  one on each line, and `Spending.SavedFilters` looks after them.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Account, Category, User}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "saved_filters" do
    field :page, Ecto.Enum, values: [:transactions, :reports], default: :transactions
    field :name, :string
    field :settings, :map
    belongs_to :user, User
    belongs_to :account, Account
    belongs_to :category, Category
  end

  def changeset(filter, params) do
    filter
    |> cast(params, [:name], message: fn _, _ -> gettext("Fill this in") end)
    |> update_change(:name, &(&1 && String.trim(&1)))
    |> validate_required([:name], message: gettext("Fill this in"))
    |> validate_length(:name, max: 100, message: gettext("This is too long"))
    |> foreign_key_constraint(:account_id)
    |> foreign_key_constraint(:category_id)
  end

  @doc "With the fields of a search in it."
  def put_address(filter, address) do
    {ids, settings} =
      Enum.split_with(address, fn {name, value} ->
        name in ["account", "category"] and match?({:ok, _}, Ecto.UUID.cast(value))
      end)

    ids = Map.new(ids)

    %{
      filter
      | settings: Map.new(settings),
        account_id: ids["account"],
        category_id: ids["category"]
    }
  end

  @doc "The fields of its search."
  def address(%__MODULE__{} = filter) do
    for {name, "" <> id} <- [{"account", filter.account_id}, {"category", filter.category_id}],
        into: filter.settings,
        do: {name, id}
  end
end
