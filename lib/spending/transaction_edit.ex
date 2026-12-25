defmodule Spending.TransactionEdit do
  @moduledoc """
  What a User decided about one Transaction, apart from what its source said
  (`Spending.Transaction`), so that a sync can't undo it. There is one at most,
  from the User the Account belongs to. A nil field, or no edit at all, means
  that they decided nothing about it.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Category, Transaction}

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "transaction_edits" do
    belongs_to :transaction, Transaction, primary_key: true
    belongs_to :category, Category
  end

  def changeset(edit, params) do
    wrong = gettext("Choose one from the list")

    edit
    |> cast(params, [:category_id], message: fn _, _ -> wrong end)
    |> foreign_key_constraint(:category_id, message: wrong)
  end
end
