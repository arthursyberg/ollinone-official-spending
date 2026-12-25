defmodule Spending.AccountChoice do
  @moduledoc """
  The Accounts that a User chooses for a Budget or a Goal, all in its one currency. Their
  changesets have `:currency` and `:account_ids`.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset

  @doc "Reads the currency of a new one. One that is there keeps its own."
  def cast_currency(%{data: %{id: nil}} = changeset, params, accounts) do
    changeset
    |> cast(params, [:currency])
    |> validate_inclusion(:currency, Enum.map(accounts, & &1.currency),
      message: gettext("Choose one from the list")
    )
  end

  def cast_currency(changeset, _, _), do: changeset

  @doc "Keeps of the chosen Accounts those among `accounts` in its currency, and wants at least one."
  def keep(changeset, accounts) do
    currency = get_field(changeset, :currency)
    chosen = get_field(changeset, :account_ids) || []
    ids = for a <- accounts, a.currency == currency, a.id in chosen, do: a.id
    changeset = put_change(changeset, :account_ids, ids)

    if ids == [],
      do: add_error(changeset, :account_ids, gettext("Choose at least one Account")),
      else: changeset
  end
end
