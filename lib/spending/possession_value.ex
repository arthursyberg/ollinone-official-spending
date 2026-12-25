defmodule Spending.PossessionValue do
  @moduledoc "What a Possession is worth from a day on, until the next value."
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Money, Possession}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "possession_values" do
    field :date, :date
    field :amount, :decimal
    field :amount_text, :string, virtual: true
    belongs_to :possession, Possession
  end

  @doc "Reads `amount_text` and `date`. Zero is for what is worth nothing any more, or sold."
  def cast_value(record, params, currency, today) do
    record
    |> cast(params, [:amount_text, :date], message: fn _, _ -> gettext("Check the date") end)
    |> validate_required([:amount_text, :date], message: gettext("Fill this in"))
    |> validate_change(:date, fn :date, date ->
      cond do
        date.year < 1900 -> [date: gettext("Check the year")]
        Date.after?(date, today) -> [date: gettext("This day is still to come")]
        true -> []
      end
    end)
    |> Money.cast_amount(:amount_text, :amount, currency)
  end
end
