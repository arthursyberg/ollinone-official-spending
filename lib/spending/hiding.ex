defmodule Spending.Hiding do
  @moduledoc """
  A User hides a Transaction from everyone else: `hidden` in its
  `Spending.TransactionEdit`. What would give it away is then Hidden too
  (`Spending.HiddenTransaction`), without being marked itself.

  What may be the same purchase is marked as well: a possible duplicate when the User
  hides one, and what comes later by `Spending.Matching`. Showing one again shows only
  that one, so a guess never shows anything.
  """
  import Ecto.Query

  alias Spending.{
    Account,
    HiddenTransaction,
    PossibleDuplicate,
    Repo,
    Sharing,
    Transaction,
    TransactionEdit
  }

  @doc "Hides the Transactions with those ids."
  @spec hide([String.t()]) :: :ok
  def hide([]), do: :ok

  def hide(ids) do
    rows =
      from t in Transaction, where: t.id in ^ids, select: %{transaction_id: t.id, hidden: true}

    Repo.insert_all(TransactionEdit, rows,
      on_conflict: {:replace, [:hidden]},
      conflict_target: :transaction_id
    )

    :ok
  end

  @doc "Hides them all if one of them is, as they are the same."
  @spec hide_alike([String.t()]) :: :ok
  def hide_alike(ids) do
    if Repo.exists?(from e in TransactionEdit, where: e.transaction_id in ^ids and e.hidden),
      do: hide(ids),
      else: :ok
  end

  @doc """
  What may be the same purchase as this one, of which nobody else may see either: those
  that the User can still see, and those that are dropped, which the bank may bring back.
  """
  @spec maybe_same(String.t()) :: {[String.t()], [String.t()]}
  def maybe_same(id) do
    asked =
      from d in PossibleDuplicate,
        where: not d.answered,
        where: d.gone_id == ^id or d.came_id == ^id,
        select:
          fragment(
            "CASE WHEN ? = ? THEN ? ELSE ? END",
            d.gone_id,
            type(^id, :binary_id),
            d.came_id,
            d.gone_id
          )

    {there, dropped} =
      from(t in Transaction,
        where: t.id in subquery(asked) or t.duplicate_of_id == ^id,
        select: {t.id, is_nil(t.dropped_at)}
      )
      |> Repo.all()
      |> Enum.split_with(&elem(&1, 1))

    {Enum.map(there, &elem(&1, 0)), Enum.map(dropped, &elem(&1, 0))}
  end

  @doc """
  Runs `change`, and then tells those who had seen something of this User's that is
  Hidden now, so that their open pages lose it. `change` must have committed when it
  returns. What was added `since` a time is left out: nobody had seen it, and telling
  them would say that there is something.
  """
  @spec telling(String.t(), DateTime.t() | nil, (-> result)) :: result when result: var
  def telling(user_id, since \\ nil, change) do
    before = kept(user_id)
    result = change.()

    case Map.drop(kept(user_id), Map.keys(before)) |> seen_before(since) do
      [] ->
        :ok

      accounts ->
        accounts |> Enum.flat_map(&Sharing.viewer_ids/1) |> Enum.uniq() |> Sharing.tell()
    end

    result
  end

  # Each with its Account and when it was added
  defp kept(user_id) do
    from(h in HiddenTransaction,
      join: t in assoc(h, :transaction),
      join: a in Account,
      on: a.id == t.account_id,
      where: a.user_id == ^user_id,
      select: {t.id, {t.account_id, t.inserted_at}}
    )
    |> Repo.all()
    |> Map.new()
  end

  defp seen_before(kept, since) do
    for {_, {account_id, at}} <- kept,
        since == nil or DateTime.before?(at, since),
        uniq: true,
        do: account_id
  end
end
