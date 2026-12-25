defmodule Spending.Possessions do
  @moduledoc "What a User owns besides their Accounts, and what it was worth when."
  import Ecto.Query
  alias Spending.{Access, Clock, Possession, PossessionValue, Repo, TimeZone}

  @doc "The User's Possessions, the oldest first, each with its `values`, the newest first."
  def list(user) do
    user
    |> Access.possessions()
    |> order_by([p], [p.inserted_at, p.id])
    |> Repo.all()
    |> with_values()
  end

  def get!(user, id) do
    case with_values([Access.possession!(user, id)]) do
      [possession] -> possession
      [] -> raise Access.NotFound
    end
  end

  # One deleted since it was read has no values any more, and is left out.
  defp with_values(possessions) do
    for %{values: [%{amount: amount, date: date} | _]} = possession <-
          Repo.preload(possessions, values: from(v in PossessionValue, order_by: [desc: v.date])),
        do: %{possession | amount: amount, date: date}
  end

  def change_new(user, params \\ %{}) do
    today = TimeZone.today(user)
    Possession.new_changeset(%Possession{date: today}, params, today)
  end

  def create(user, params) do
    today = TimeZone.today(user)

    Repo.transact(fn ->
      with {:ok, possession} <-
             %Possession{user_id: user.id, date: today, inserted_at: Clock.now()}
             |> Possession.new_changeset(params, today)
             |> Repo.insert() do
        put_value(possession, possession.date, possession.amount)
        {:ok, possession}
      end
    end)
  end

  def change_name(possession, params \\ %{}), do: Possession.name_changeset(possession, params)

  def rename(user, id, params),
    do: user |> Access.possession!(id) |> Possession.name_changeset(params) |> Repo.update()

  def change_value(user, possession, params \\ %{}) do
    today = TimeZone.today(user)

    PossessionValue.cast_value(
      %PossessionValue{date: today},
      params,
      possession.currency,
      today
    )
  end

  @doc "It is worth that from that day on. A value of the same day is replaced."
  def add_value(user, id, params) do
    possession = Access.possession!(user, id)

    with {:ok, value} <-
           user |> change_value(possession, params) |> Ecto.Changeset.apply_action(:insert),
         do: {:ok, put_value(possession, value.date, value.amount)}
  end

  defp put_value(possession, date, amount) do
    Repo.insert!(%PossessionValue{possession_id: possession.id, date: date, amount: amount},
      on_conflict: {:replace, [:amount]},
      conflict_target: [:possession_id, :date]
    )
  end

  @doc "Takes back a value typed by mistake. The only one there is stays."
  def remove_value(user, id, value_id) do
    possession = get!(user, id)

    with [_, _ | _] <- possession.values,
         %{} = value <- Enum.find(possession.values, &(&1.id == value_id)),
         do: Repo.delete!(value, allow_stale: true)

    :ok
  end

  def delete!(user, id),
    do: user |> Access.possession!(id) |> Repo.delete!(allow_stale: true)
end
