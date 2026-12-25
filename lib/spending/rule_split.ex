defmodule Spending.RuleSplit do
  @moduledoc "A part, in percent, that a `Spending.Rule` takes off for another Category."
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Category, Rule}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "rule_splits" do
    belongs_to :rule, Rule
    belongs_to :category, Category
    field :position, :integer
    field :percent, :integer
  end

  def changeset(split, params, position) do
    wrong = gettext("Choose one from the list")
    percent = gettext("Write a whole number from 1 to 100")
    message = fn field, _ -> if field == :percent, do: percent, else: wrong end

    split
    |> cast(params, [:category_id, :percent], message: message)
    |> put_change(:position, position + 1)
    |> validate_required(:category_id, message: wrong)
    |> validate_required(:percent, message: percent)
    |> validate_inclusion(:percent, 1..100, message: percent)
    |> validate_change(:category_id, fn field, id ->
      if Ecto.UUID.cast(id) == :error, do: [{field, wrong}], else: []
    end)
    |> foreign_key_constraint(:category_id, message: wrong)
  end
end
