defmodule Spending.User do
  @moduledoc "Someone who has signed in here through the Hub. `sub` is the Hub's lasting name for them."
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}

  schema "users" do
    field :sub, :string
    field :username, :string
    # An IANA name. Read it with `Spending.TimeZone.of/1`.
    field :time_zone, :string
    # The day their month starts on. `Spending.Month` works with it.
    field :month_start, :integer, default: 1
    # Names of sections. `Spending.Overview` works with both.
    field :overview_order, {:array, :string}, default: []
    field :overview_hidden, {:array, :string}, default: []
    # Hashes of the setup tokens of Connections that are gone
    field :used_tokens, {:array, :binary}, default: [], redact: true, load_in_query: false
    field :signed_in_at, :utc_datetime_usec
    field :inserted_at, :utc_datetime_usec
  end
end
