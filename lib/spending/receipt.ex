defmodule Spending.Receipt do
  @moduledoc """
  A photo or PDF that a User added to a Transaction. Its file, named by its `id`, is in
  the App's file storage (`Spending.Receipts`). `type` is what the file really is.

  One that is `removed` is kept only for as long as that can be undone. `merged_from_id`
  is the possible duplicate it came with, when its User said that the two are one.
  """
  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: false}
  @foreign_key_type :binary_id

  schema "receipts" do
    belongs_to :transaction, Spending.Transaction
    field :type, Ecto.Enum, values: [:jpeg, :png, :webp, :pdf]
    field :size, :integer
    field :removed, :boolean, default: false
    field :merged_from_id, :binary_id
    field :inserted_at, :utc_datetime_usec
  end
end
