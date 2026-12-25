defmodule Spending.Holding do
  @moduledoc """
  A lot of something held in an investment Account, as the bank last sent it.
  Several lots of one holding are several rows, which `list/1` adds up. Its bank may
  leave out how many shares it is, or its value.
  """
  use Ecto.Schema
  import Ecto.Query
  alias Spending.{Account, Repo}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "holdings" do
    field :symbol, :string
    field :name, :string
    field :currency, :string
    field :shares, :decimal
    field :value, :decimal
    belongs_to :account, Account
  end

  @doc "Keeps these, from `Spending.SimpleFIN`, in place of what was there."
  def replace(account_id, holdings) do
    Repo.delete_all(from h in __MODULE__, where: h.account_id == ^account_id)

    rows =
      for h <- holdings, do: Map.merge(h, %{id: Ecto.UUID.generate(), account_id: account_id})

    for rows <- Enum.chunk_every(rows, 1000), do: Repo.insert_all(__MODULE__, rows)
  end

  @doc "Those of one Account are now in another, which is the same one, in place of its own if there are any."
  def move(from_id, to_id) do
    moved = from h in __MODULE__, where: h.account_id == ^from_id

    if Repo.exists?(moved) do
      Repo.delete_all(from h in __MODULE__, where: h.account_id == ^to_id)
      Repo.update_all(moved, set: [account_id: to_id])
    end
  end

  @doc """
  What is held in an Account that came from `Spending.Access`, the most valuable
  first. The shares or value of a holding are nil if any of its lots lacks them.
  """
  def list(%Account{id: id}) do
    Repo.all(
      from h in __MODULE__,
        where: h.account_id == ^id,
        group_by: [h.currency, fragment("COALESCE(?, lower(?))", h.symbol, h.name)],
        order_by: [
          fragment("sum(?) DESC NULLS LAST", h.value),
          fragment("COALESCE(?, lower(?))", h.symbol, h.name)
        ],
        select: %{
          symbol: max(h.symbol),
          name: min(h.name),
          currency: h.currency,
          shares: fragment("CASE WHEN count(?) = count(*) THEN sum(?) END", h.shares, h.shares),
          value: fragment("CASE WHEN count(?) = count(*) THEN sum(?) END", h.value, h.value)
        }
    )
  end
end
