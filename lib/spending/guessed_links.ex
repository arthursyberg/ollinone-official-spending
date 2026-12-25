defmodule Spending.GuessedLinks do
  @moduledoc """
  Stores what `Spending.Refunds` and `Spending.Transfers` guess: which Transaction one
  belongs to, in a `field` of its own.
  """
  import Ecto.Query
  alias Spending.{Repo, Transaction, UserLock}

  @doc """
  Replaces all of the User's with what `guess` returns, a map of ids. It runs while the
  User is held (`Spending.UserLock`).
  """
  @spec replace(user_id :: String.t(), atom, (-> %{String.t() => String.t()})) :: :ok
  def replace(user_id, field, guess) do
    UserLock.run(user_id, fn ->
      links = guess.()
      there = links |> Map.values() |> keep() |> MapSet.new()
      had = had(user_id, field)

      for id <- Enum.uniq(Map.keys(links) ++ Map.keys(had)),
          # In a list, as `for` would leave out one that is nil.
          link <- [if(links[id] in there, do: links[id])],
          link != had[id] do
        Repo.update_all(from(t in Transaction, where: t.id == ^id), set: [{field, link}])
      end
    end)

    :ok
  end

  defp had(user_id, field) do
    from(t in Transaction,
      join: a in assoc(t, :account),
      where: a.user_id == ^user_id and not is_nil(field(t, ^field)),
      select: {t.id, field(t, ^field)}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc "Which of these Transactions there are. They can't be deleted before the database transaction ends."
  def keep(ids) do
    ids = ids |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Repo.all(
      from t in Transaction,
        where: t.id in ^ids,
        order_by: t.id,
        select: t.id,
        lock: "FOR KEY SHARE"
    )
  end
end
