defmodule Spending.SavedFilters do
  @moduledoc "The searches that a User saved (`Spending.SavedFilter`)."
  alias Spending.{Access, Repo, SavedFilter}

  @doc "Those of the User, by name."
  def list(user),
    do:
      user
      |> Access.filters()
      |> Repo.all()
      |> Enum.sort_by(&{String.downcase(&1.name), &1.id})

  def change(params \\ %{}), do: SavedFilter.changeset(%SavedFilter{}, params)

  @doc "Saves the search with those fields, in place of one that has the name."
  @spec save(Spending.User.t(), map, map) :: {:ok, SavedFilter.t()} | {:error, Ecto.Changeset.t()}
  def save(user, address, params) do
    %SavedFilter{user_id: user.id}
    |> SavedFilter.put_address(address)
    |> SavedFilter.changeset(params)
    |> Repo.insert(
      on_conflict: {:replace, [:settings, :account_id, :category_id]},
      conflict_target: [:user_id, :name]
    )
  end

  def delete!(user, id), do: user |> Access.filter!(id) |> Repo.delete!(allow_stale: true)
end
