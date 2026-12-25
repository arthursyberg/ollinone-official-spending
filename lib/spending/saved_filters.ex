defmodule Spending.SavedFilters do
  @moduledoc "The searches and reports that a User saved (`Spending.SavedFilter`)."
  import Ecto.Query
  alias Spending.{Access, Account, Repo, SavedFilter}

  @type page :: :transactions | :reports

  @doc "Those of the User for that page, by name."
  @spec list(Spending.User.t(), page) :: [SavedFilter.t()]
  def list(user, page \\ :transactions) do
    user
    |> Access.filters()
    |> where([f], f.page == ^page)
    |> Repo.all()
    |> only_seen(user)
    |> Enum.sort_by(&{String.downcase(&1.name), &1.id})
  end

  # Of several Accounts, those that the User can't see now are left out. Without any of
  # them, it would find far more than it was saved for.
  defp only_seen(filters, user) do
    seen =
      if Enum.any?(filters, & &1.settings["account"]),
        do: user |> Access.accounts() |> Repo.all() |> MapSet.new(& &1.id)

    Enum.flat_map(filters, fn %{settings: settings} = filter ->
      with %{"account" => ids} when ids not in ["all", "counted"] <- settings,
           false <- String.starts_with?(ids, "budget:") do
        case ids |> String.split("\n") |> Enum.uniq() |> Enum.filter(&(&1 in seen)) do
          [] -> []
          ids -> [%{filter | settings: %{settings | "account" => Enum.join(ids, "\n")}}]
        end
      else
        _ -> [filter]
      end
    end)
  end

  def change(params \\ %{}), do: SavedFilter.changeset(%SavedFilter{}, params)

  @doc "Saves the search with those fields, in place of one that has the name."
  @spec save(Spending.User.t(), page, map, map) ::
          {:ok, SavedFilter.t()} | {:error, Ecto.Changeset.t()}
  def save(user, page \\ :transactions, address, params) do
    %SavedFilter{user_id: user.id, page: page}
    |> SavedFilter.put_address(address)
    |> SavedFilter.changeset(params)
    |> Repo.insert(
      on_conflict: {:replace, [:settings, :account_id, :category_id]},
      conflict_target: [:user_id, :page, :name]
    )
  end

  def delete!(user, id), do: user |> Access.filter!(id) |> Repo.delete!(allow_stale: true)

  @doc "Those with an Account or Category have another one from now on."
  @spec move(Account | Spending.Category, String.t(), String.t()) :: :ok
  def move(what, from, to) do
    field = if what == Account, do: :account_id, else: :category_id
    Repo.update_all(where(SavedFilter, ^[{field, from}]), set: [{field, to}])

    from(f in SavedFilter,
      where: fragment("strpos(?::text, ?) > 0", f.settings, ^from),
      update: [set: [settings: fragment("replace(?::text, ?, ?)::jsonb", f.settings, ^from, ^to)]]
    )
    |> Repo.update_all([])

    :ok
  end
end
