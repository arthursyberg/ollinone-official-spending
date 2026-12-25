defmodule Spending.UserLock do
  @moduledoc """
  Holds a User until the running database transaction ends, so that no sync, change or
  deletion of theirs is halfway, and two changes in two windows come one after the other.
  It comes before every other lock: of Categories, and then of Transactions.
  """
  import Ecto.Query
  alias Spending.{Repo, User}

  @doc "Raises if they are gone."
  @spec hold!(user_id :: String.t()) :: String.t()
  def hold!(user_id), do: Repo.one!(query(user_id))

  @doc """
  Runs `change` in a database transaction with the User held, and says whether it did: a
  User who was deleted meanwhile needs nothing any more.
  """
  @spec run(user_id :: String.t(), (-> term)) :: boolean
  def run(user_id, change) do
    {:ok, there} =
      Repo.transaction(fn ->
        there = Repo.one(query(user_id)) != nil
        if there, do: change.()
        there
      end)

    there
  end

  defp query(user_id),
    do: from(u in User, where: u.id == ^user_id, select: u.id, lock: "FOR NO KEY UPDATE")
end
