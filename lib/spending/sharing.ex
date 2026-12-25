defmodule Spending.Sharing do
  @moduledoc """
  An owner shares an Account with Users they name, who can then look at it but
  change nothing (`Spending.Access`). There is no sharing with everyone at once.

  The one it is shared with may count it in their own totals, or remove it, which
  ends the sharing. When somebody can see less than before, call `tell/1`: their
  open pages load again.
  """
  import Ecto.Query
  alias Spending.{Access, Account, BudgetAccount, BudgetShare, Clock, Repo, Share, Updates, User}

  @doc "Whom the User shares their Account with, by name."
  @spec viewers(User.t(), String.t()) :: [User.t()]
  def viewers(user, account_id) do
    account = Access.account!(user, account_id, :change)

    Repo.all(
      from u in User,
        join: s in Share,
        on: s.user_id == u.id,
        where: s.account_id == ^account.id,
        order_by: [u.username, u.id]
    )
  end

  @doc """
  Shares the User's Account with the one of that username. What can be wrong:
  `:unknown`, as nobody of that name has opened Spending, `:self` and `:already`.
  """
  @spec share(User.t(), String.t(), String.t()) ::
          {:ok, User.t()} | {:error, :empty | :unknown | :self | :already}
  def share(user, account_id, username) do
    account = Access.account!(user, account_id, :change)
    with {:ok, viewer} <- find(user, username), do: insert(account, viewer)
  end

  @doc "The one of that username, for the User to share something with."
  @spec find(User.t(), String.t()) :: {:ok, User.t()} | {:error, :empty | :unknown | :self}
  def find(%User{id: id}, username) do
    # The Hub has them in lowercase only.
    case username |> String.trim() |> String.downcase() do
      "" ->
        {:error, :empty}

      username ->
        case named(username) do
          nil -> {:error, :unknown}
          %User{id: ^id} -> {:error, :self}
          viewer -> {:ok, viewer}
        end
    end
  end

  # The Hub gives a name again once its User is renamed or gone, and Spending may
  # still have that one under it. Whoever came with it last has it.
  defp named(username) do
    Repo.one(
      from u in User,
        where: u.username == ^username,
        order_by: [desc_nulls_last: u.signed_in_at, desc: u.inserted_at],
        limit: 1
    )
  end

  defp insert(account, viewer) do
    row = %{account_id: account.id, user_id: viewer.id, inserted_at: Clock.now()}

    case Repo.insert_all(Share, [row], on_conflict: :nothing) do
      {1, _} -> Updates.changed(account.user_id) && {:ok, viewer}
      {0, _} -> {:error, :already}
    end
  end

  @doc "The User stops sharing their Account with that one, at once."
  @spec stop!(User.t(), String.t(), String.t()) :: :ok
  def stop!(user, account_id, viewer_id) do
    account = Access.account!(user, account_id, :change)

    # One that isn't there was stopped or removed already.
    for %{id: id} <- viewers(user, account.id), id == viewer_id do
      unshare(account.id, id)
      tell([id])
    end

    :ok
  end

  @doc "Whether the User has an Account that is shared with them in their own totals."
  @spec count!(User.t(), String.t(), boolean) :: :ok
  def count!(user, account_id, counted) do
    user |> Access.share!(account_id) |> Ecto.Changeset.change(counted: counted) |> Repo.update!()
    Updates.changed(user.id)
  end

  @doc "Since when each Account that is shared with the User is, by its id."
  @spec since(User.t()) :: %{String.t() => DateTime.t()}
  def since(user) do
    from(s in Share, where: s.user_id == ^user.id, select: {s.account_id, s.inserted_at})
    |> Repo.all()
    |> Map.new()
  end

  # One of a Deleted User goes with the last one it is shared with. The lock makes two who
  # leave at once see each other.
  defp unshare(account_id, viewer_id) do
    {:ok, _} =
      Repo.transact(fn ->
        frozen =
          Repo.one(
            from a in Account,
              where: a.id == ^account_id,
              lock: "FOR UPDATE",
              select: is_nil(a.user_id)
          )

        shares = from s in Share, where: s.account_id == ^account_id
        Repo.delete_all(from s in shares, where: s.user_id == ^viewer_id)

        if frozen and not Repo.exists?(shares),
          do: Repo.delete_all(from a in Account, where: a.id == ^account_id)

        {:ok, nil}
      end)
  end

  @doc """
  The User no longer wants to see an Account that is shared with them. Only its owner can
  bring it back, and if that one was deleted, nobody.
  """
  @spec remove!(User.t(), String.t()) :: :ok
  def remove!(user, account_id) do
    unshare(Access.share!(user, account_id).account_id, user.id)
    tell([user.id])
  end

  @doc """
  The ids of all who see something of an Account, to `tell/1` once that is gone: whom it is
  shared with, and whom a Budget is that covers it.
  """
  def viewer_ids(account_id) do
    budgets =
      from s in BudgetShare,
        join: c in BudgetAccount,
        on: c.budget_id == s.budget_id,
        where: c.account_id == ^account_id,
        select: s.user_id

    Repo.all(
      from s in Share, where: s.account_id == ^account_id, select: s.user_id, union: ^budgets
    )
  end

  @doc "This process gets `:access_lost` from here on, whenever the User can see less than before."
  def subscribe(user), do: Phoenix.PubSub.subscribe(Spending.PubSub, topic(user.id))

  @doc """
  Tells the open pages of those Users, but not the one that did it, that they can
  see less. Only after that is committed, as they load again.
  """
  def tell(user_ids) do
    for id <- user_ids,
        do: Phoenix.PubSub.broadcast_from(Spending.PubSub, self(), topic(id), :access_lost)

    # What they see now is what the next change is compared with.
    Updates.changed(nil)
  end

  defp topic(user_id), do: "access:#{user_id}"
end
