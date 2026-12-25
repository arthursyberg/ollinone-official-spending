defmodule Spending.Possession do
  @moduledoc """
  Something a User owns that isn't an Account, such as a home. It is worth what the
  User typed last (`Spending.PossessionValue`), which `Spending.Possessions` puts in
  `amount` and `date`. For a new one, those are its first value.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Money, PossessionValue, User}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "possessions" do
    field :name, :string
    field :currency, :string, default: "USD"
    field :inserted_at, :utc_datetime_usec
    field :amount_text, :string, virtual: true
    field :amount, :decimal, virtual: true
    field :date, :date, virtual: true
    belongs_to :user, User
    has_many :values, PossessionValue
  end

  def new_changeset(possession, params, today) do
    possession
    |> cast(params, [:currency])
    |> validate_inclusion(:currency, Money.currencies(),
      message: gettext("Choose one from the list")
    )
    |> name_changeset(params)
    |> then(&PossessionValue.cast_value(&1, params, get_field(&1, :currency), today))
  end

  def name_changeset(possession, params) do
    possession
    |> cast(params, [:name])
    |> validate_required([:name], message: gettext("Fill this in"))
    |> validate_length(:name, max: 100, message: gettext("This is too long"))
  end
end
