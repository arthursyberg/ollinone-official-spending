defmodule Spending.Access do
  @moduledoc """
  The one place that decides what a User may see and change. Every page, total,
  export and live update starts from here, never from `Spending.Account` or
  `Spending.Transaction` directly.

  Every Account is Private: it and what is in it exist only for the User it
  belongs to. Spending doesn't know who is an Admin, so they get no exception.

  Lists start from the queries `accounts/1` and `transactions/2`. One Account or
  Transaction, or several, are fetched with what for, `:see` or `:change`, which raises
  `NotFound`, a 404, for a User who may not know it exists. To `:change` one that they
  can see but not change raises `Forbidden`, a 403. In a live event either one
  ends the page, which the browser then loads again.

  Categories are the household's, so every User sees them all. One is changed only
  by the User who added it, or by anyone once that User was deleted; a ready-made
  one by nobody.
  """
  import Ecto.Query

  alias Spending.{
    Account,
    Category,
    Connection,
    Duplicates,
    Possession,
    Repo,
    Rule,
    Transaction,
    Transfer,
    User
  }

  defmodule NotFound do
    @moduledoc "It isn't there, or this User can't see it. Which one is never said."
    defexception message: "not found", plug_status: 404
  end

  defmodule Forbidden do
    @moduledoc "This User can see it, but not change it."
    defexception message: "not theirs to change", plug_status: 403
  end

  @type purpose :: :see | :change

  @doc "The Accounts a User can see."
  @spec accounts(User.t()) :: Ecto.Query.t()
  def accounts(%User{id: id}), do: from(a in Account, as: :account, where: a.user_id == ^id)

  @doc "The Transactions a User can see, or may change. Joined and loaded: `:account`, `:guessed_category`, and `:edit` with its `:category`. Loaded: its `:parts` with their `:category`, the `:splits` of its `:edit`, `:splits_by_rule`, `:refund`, `:transfer` if the User sees both sides, and the unanswered `:may_have_become` and `:may_have_been`."
  @spec transactions(User.t(), purpose) :: Ecto.Query.t()
  def transactions(%User{} = user, purpose \\ :see) when purpose in [:see, :change] do
    from [transaction: t, account: a] in seen(user),
      left_join: e in assoc(t, :edit),
      as: :edit,
      left_join: c in assoc(e, :category),
      as: :category,
      left_join: g in assoc(t, :guessed_category),
      preload: [account: a, guessed_category: g, edit: {e, category: c}],
      preload: [:refund, :splits_by_rule, parts: :category, edit: :splits],
      preload: [transfer: ^transfers(user)],
      preload: [may_have_become: ^Duplicates.open(), may_have_been: ^Duplicates.open()]
  end

  # Those a User can see, with nothing else about them.
  defp seen(user) do
    from t in Transaction,
      as: :transaction,
      join: a in subquery(accounts(user)),
      as: :account,
      on: a.id == t.account_id,
      where: is_nil(t.dropped_at)
  end

  @doc """
  The Transfers whose `other` side the User can see. That one was moved says that
  there is another Account, so join this to Transactions they can see.
  """
  @spec transfers(User.t()) :: Ecto.Query.t()
  def transfers(user) do
    others = from [transaction: t] in seen(user), select: t.id
    from x in Transfer, where: x.other_id in subquery(others)
  end

  @doc "The User's own SimpleFIN Connections. Nobody else ever sees one, whatever is Shared."
  @spec connections(User.t()) :: Ecto.Query.t()
  def connections(%User{id: id}), do: from(c in Connection, where: c.user_id == ^id)

  @spec connection!(User.t(), String.t()) :: Connection.t()
  def connection!(user, id), do: user |> connections() |> where([c], c.id == ^uuid!(id)) |> one!()

  @doc "The User's own Rules. Nobody else ever sees one."
  @spec rules(User.t()) :: Ecto.Query.t()
  def rules(%User{id: id}), do: from(r in Rule, where: r.user_id == ^id)

  @spec rule!(User.t(), String.t()) :: Rule.t()
  def rule!(user, id), do: user |> rules() |> where([r], r.id == ^uuid!(id)) |> one!()

  @doc "The User's own Possessions. Nobody else ever sees one."
  @spec possessions(User.t()) :: Ecto.Query.t()
  def possessions(%User{id: id}), do: from(p in Possession, where: p.user_id == ^id)

  @spec possession!(User.t(), String.t()) :: %Possession{}
  def possession!(user, id), do: user |> possessions() |> where([p], p.id == ^uuid!(id)) |> one!()

  @spec account!(User.t(), String.t(), purpose) :: Account.t()
  def account!(user, id, purpose) when purpose in [:see, :change],
    do: user |> accounts() |> where([account: a], a.id == ^uuid!(id)) |> one!()

  @spec transaction!(User.t(), String.t(), purpose) :: Transaction.t()
  def transaction!(user, id, purpose) when purpose in [:see, :change],
    do: user |> transactions() |> where([transaction: t], t.id == ^uuid!(id)) |> one!()

  @doc "Each of the Transactions with those ids, in no order."
  @spec transactions!(User.t(), [String.t()], purpose) :: [Transaction.t()]
  def transactions!(user, ids, purpose) do
    ids = ids |> Enum.map(&uuid!/1) |> Enum.uniq()
    found = user |> transactions(purpose) |> where([transaction: t], t.id in ^ids) |> Repo.all()
    if length(found) == length(ids), do: found, else: raise(NotFound)
  end

  @spec category!(User.t(), String.t(), purpose) :: Category.t()
  def category!(user, id, purpose) when purpose in [:see, :change],
    do: from(c in Category, where: c.id == ^uuid!(id)) |> one!() |> permit!(user, purpose)

  # What the User can see, if they may also do with it what it is for.
  defp permit!(record, user, purpose) do
    if purpose == :see or may_change?(user, record), do: record, else: raise(Forbidden)
  end

  @doc "Whether the User may rename and delete the Category."
  @spec may_change?(User.t(), Category.t()) :: boolean
  def may_change?(%User{id: id}, %Category{} = category),
    do: is_nil(category.key) and category.user_id in [nil, id]

  defp one!(query), do: Repo.one(query) || raise(NotFound)

  defp uuid!(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id
      :error -> raise NotFound
    end
  end
end
