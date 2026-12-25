defmodule Spending.AlertLimit do
  @moduledoc "From which amount on a User wants an Alert, in one currency. See `Spending.AlertSettings`."
  use Ecto.Schema

  @primary_key false
  schema "alert_limits" do
    field :user_id, :binary_id, primary_key: true
    field :kind, Ecto.Enum, values: [:large, :low], primary_key: true
    field :currency, :string, primary_key: true
    # nil for no Alert
    field :amount, :decimal
  end
end
