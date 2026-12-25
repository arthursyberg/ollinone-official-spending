defmodule Spending.Balance do
  @moduledoc """
  What a bank reported for an Account, and since when. It holds until the next one.
  `Spending.Sync` records it with every sync, and a row is added only when the
  balance changed. It is kept as the bank sent it: `Spending.Account.bank_balance/1`
  says what is owed, so a better guess about that also puts the past right.
  """
  use Ecto.Schema
  import Ecto.Query
  alias Spending.{Account, Repo}

  @primary_key false
  schema "balances" do
    belongs_to :account, Account, type: :binary_id, primary_key: true
    field :at, :utc_datetime_usec, primary_key: true
    field :reported, :decimal
  end

  def record(account_id, reported, now) do
    last =
      Repo.one(
        from b in __MODULE__,
          where: b.account_id == ^account_id,
          order_by: [desc: b.at],
          limit: 1,
          select: b.reported
      )

    if last == nil or not Decimal.equal?(last, reported) do
      Repo.insert!(%__MODULE__{account_id: account_id, at: now, reported: reported},
        on_conflict: {:replace, [:reported]},
        conflict_target: [:account_id, :at]
      )
    end
  end

  @doc "The history of one Account goes on in another, which is the same one."
  def move(from_id, to_id) do
    times = from b in __MODULE__, where: b.account_id == ^from_id, select: b.at

    Repo.delete_all(
      from b in __MODULE__, where: b.account_id == ^to_id and b.at in subquery(times)
    )

    Repo.update_all(from(b in __MODULE__, where: b.account_id == ^from_id),
      set: [account_id: to_id]
    )
  end
end
