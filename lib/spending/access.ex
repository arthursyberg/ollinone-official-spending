defmodule Spending.Access do
  @moduledoc """
  The one place that decides what a User may see and change. Every page, total,
  export and live update starts from here, never from `Spending.Account` or
  `Spending.Transaction` directly.

  An Account is Private: it and what is in it exist only for the User it belongs
  to, and for those they shared it with (`Spending.Sharing`), who can see it but
  change nothing. Spending doesn't know who is an Admin, so they get no exception.

  What such a viewer sees of an Account has `shared_by`, its owner's name. How the
  owner arranged it is left out, and so is what is behind a link to a Transaction
  that the viewer can't see: a refund, a Transfer or a refund's Categories. `seen/1`
  is where a Transaction is kept from somebody, such as a Hidden one
  (`Spending.Hiding`); all of that then follows.

  Lists start from the queries `accounts/1` and `transactions/2`. One Account or
  Transaction, or several, are fetched with what for, `:see` or `:change`, which raises
  `NotFound`, a 404, for a User who may not know it exists. To `:change` one that they
  can see but not change raises `Forbidden`, a 403. In a live event either one
  ends the page, which the browser then loads again.

  An Account of a Deleted User has no User (`Account.frozen?/1`), so nobody may change
  it, and `shared_by` says so. A query that compares `user_id` with anyone's must do
  what it should when it is null.

  Categories are the household's, so every User sees them all. One is changed only
  by the User who added it, or by anyone once that User was deleted; a ready-made
  one by nobody.
  """
  import Ecto.Query

  alias Spending.{
    Account,
    Alert,
    Budget,
    BudgetShare,
    Category,
    Connection,
    Duplicates,
    Goal,
    HiddenTransaction,
    Possession,
    Receipt,
    RecurringChoice,
    Refund,
    Repo,
    Rule,
    SavedFilter,
    Share,
    Transaction,
    TransactionPart,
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

  # Those they may change, and those they deleted in a Manual Account
  @type to_undo :: :undo

  @doc "The Accounts a User can see, with `shared_by` and `counted`, or those they may change: their own."
  @spec accounts(User.t(), purpose) :: Ecto.Query.t()
  def accounts(user, purpose \\ :see)

  def accounts(%User{id: id}, :change),
    do: from(a in Account, as: :account, where: a.user_id == ^id)

  def accounts(%User{id: id}, :see) do
    from a in Account,
      as: :account,
      left_join: s in Share,
      on: s.account_id == a.id and s.user_id == ^id,
      left_join: o in User,
      on: o.id == a.user_id,
      where: a.user_id == ^id or not is_nil(s.user_id),
      select_merge: %{
        shared_by:
          fragment(
            "CASE WHEN ? = ? THEN NULL ELSE COALESCE(?, ?) END",
            a.user_id,
            type(^id, :binary_id),
            o.username,
            type(^Account.deleted_user(), :string)
          ),
        counted: coalesce(s.counted, true),
        # What its owner keeps to themselves: their group, and the bank's name for one
        # that they gave another.
        group: fragment("CASE WHEN ? = ? THEN ? END", a.user_id, type(^id, :binary_id), a.group),
        name:
          fragment(
            "CASE WHEN ? = ? THEN ? ELSE COALESCE(?, ?) END",
            a.user_id,
            type(^id, :binary_id),
            a.name,
            a.chosen_name,
            a.name
          )
      }
  end

  @doc "The Transactions a User can see, or may change. Joined and loaded: `:account`, `:guessed_category`, and `:edit` with its `:category`. Loaded: its `:parts` with their `:category`, the `:splits` of its `:edit`, `:splits_by_rule`, `:refund` and `:transfer` if the User sees both sides, `:hiding` if it is kept from everyone else, and the unanswered `:may_have_become` and `:may_have_been`."
  @spec transactions(User.t(), purpose | to_undo) :: Ecto.Query.t()
  def transactions(%User{} = user, purpose \\ :see) when purpose in [:see, :change, :undo] do
    from [transaction: t, account: a] in only(user, purpose),
      left_join: e in assoc(t, :edit),
      as: :edit,
      left_join: c in assoc(e, :category),
      as: :category,
      left_join: g in assoc(t, :guessed_category),
      preload: [account: a, guessed_category: g, edit: {e, category: c}],
      preload: [:splits_by_rule, :hiding, edit: :splits],
      # Joined, as a Category may be deleted between two queries
      preload: [
        parts:
          ^from(p in parts(user), left_join: c in assoc(p, :category), preload: [category: c])
      ],
      preload: [refund: ^refunds(user), transfer: ^transfers(user)],
      preload: [may_have_become: ^Duplicates.open(), may_have_been: ^Duplicates.open()]
  end

  defp only(user, :see), do: seen(user)
  defp only(user, :change), do: user |> seen() |> where([account: a], a.user_id == ^user.id)

  # A bank's that is dropped only comes back if the bank says so.
  defp only(user, :undo) do
    from [transaction: t, account: a] in with_dropped(user),
      where: a.user_id == ^user.id,
      where: is_nil(t.dropped_at) or is_nil(a.source_id)
  end

  defp with_dropped(user) do
    from t in Transaction,
      as: :transaction,
      join: a in subquery(accounts(user)),
      as: :account,
      on: a.id == t.account_id
  end

  # Those a User can see, with nothing else about them.
  defp seen(user) do
    from [transaction: t, account: a] in with_dropped(user),
      where: is_nil(t.dropped_at),
      where:
        a.user_id == ^user.id or
          t.id not in subquery(from h in HiddenTransaction, select: h.transaction_id)
  end

  @doc """
  The Transfers whose `other` side the User can see. That one was moved says that
  there is another Account, so join this to Transactions they can see.
  """
  @spec transfers(User.t()) :: Ecto.Query.t()
  def transfers(user), do: from(x in Transfer, where: x.other_id in subquery(seen_ids(user)))

  @doc "The refunds whose purchase the User can see. Join this to Transactions they can see."
  @spec refunds(User.t()) :: Ecto.Query.t()
  def refunds(user), do: from(r in Refund, where: r.purchase_id in subquery(seen_ids(user)))

  @doc """
  What of each Transaction is for which Category, as the User may know it: a refund
  has the Categories of its purchase only if they can see that one. Anything by
  Category adds this up, joined to Transactions they can see.
  """
  @spec parts(User.t()) :: Ecto.Query.t()
  def parts(user) do
    from p in TransactionPart,
      where:
        is_nil(p.purchase_id) or
          p.with_purchase == p.purchase_id in subquery(seen_ids(user))
  end

  @doc """
  What is left of the User's Transactions, in a query of `transactions/2` for them, once
  others see what it comes to. For `:others` that is all but the Hidden ones, whosever
  they are. For another User, it is also only what is the User's own or in an Account that
  this one sees: whoever shared one with the User didn't share it with them.
  """
  @spec shown(Ecto.Query.t(), User.t(), :others | User.t()) :: Ecto.Query.t()
  def shown(query, _user, :others) do
    from [transaction: t] in query,
      where: t.id not in subquery(from h in HiddenTransaction, select: h.transaction_id)
  end

  def shown(query, user, %User{} = viewer) do
    theirs = from [account: a] in exclude(accounts(viewer), :select), select: a.id

    from [transaction: t, account: a] in shown(query, user, :others),
      where: a.user_id == ^user.id or a.id in subquery(theirs)
  end

  @doc """
  As `transfers/1` and `parts/1` for the User, but without what would tell `viewer`, who
  sees one side of a link in an Account that is shared with them, of another side that they
  can't see. Of what they see no side of, only sums ever reach them.
  """
  @spec transfers(User.t(), User.t()) :: Ecto.Query.t()
  def transfers(user, viewer) do
    from x in transfers(user),
      where:
        x.transaction_id not in subquery(seen_ids(viewer)) or
          x.other_id in subquery(seen_ids(viewer))
  end

  @spec parts(User.t(), User.t()) :: Ecto.Query.t()
  def parts(user, viewer) do
    from p in TransactionPart,
      where:
        is_nil(p.purchase_id) or
          p.with_purchase ==
            (p.purchase_id in subquery(seen_ids(user)) and
               (p.transaction_id not in subquery(seen_ids(viewer)) or
                  p.purchase_id in subquery(seen_ids(viewer))))
  end

  defp seen_ids(user), do: from([transaction: t] in seen(user), select: t.id)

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

  @doc "The User's own saved filters, without those for an Account that they can't see now."
  @spec filters(User.t()) :: Ecto.Query.t()
  def filters(%User{id: id} = user) do
    seen = user |> accounts() |> exclude(:select) |> select([account: a], a.id)

    from f in SavedFilter,
      where: f.user_id == ^id and (is_nil(f.account_id) or f.account_id in subquery(seen))
  end

  @spec filter!(User.t(), String.t()) :: SavedFilter.t()
  def filter!(user, id), do: user |> filters() |> where([f], f.id == ^uuid!(id)) |> one!()

  @doc "The User's own Possessions. Nobody else ever sees one."
  @spec possessions(User.t()) :: Ecto.Query.t()
  def possessions(%User{id: id}), do: from(p in Possession, where: p.user_id == ^id)

  @spec possession!(User.t(), String.t()) :: %Possession{}
  def possession!(user, id), do: user |> possessions() |> where([p], p.id == ^uuid!(id)) |> one!()

  @doc "The User's own Goals. Nobody else ever sees one."
  @spec goals(User.t()) :: Ecto.Query.t()
  def goals(%User{id: id}), do: from(g in Goal, where: g.user_id == ^id)

  @spec goal!(User.t(), String.t()) :: Goal.t()
  def goal!(user, id), do: user |> goals() |> where([g], g.id == ^uuid!(id)) |> one!()

  @doc "The User's own Alerts, dismissed ones too. Nobody else ever sees one."
  @spec alerts(User.t()) :: Ecto.Query.t()
  def alerts(%User{id: id}), do: from(a in Alert, where: a.user_id == ^id)

  @doc """
  The Budgets a User can see: their own, and with `shared_by`, its owner's name, those
  that are shared with them. Of such a one they may know its limits and what those come
  to for them (`Spending.Budgets.list/1`), and nothing else: not which Accounts it covers.
  """
  @spec budgets(User.t()) :: Ecto.Query.t()
  def budgets(%User{id: id}) do
    from b in Budget,
      as: :budget,
      left_join: s in BudgetShare,
      on: s.budget_id == b.id and s.user_id == ^id,
      join: o in User,
      on: o.id == b.user_id,
      where: b.user_id == ^id or not is_nil(s.user_id),
      select_merge: %{
        shared_by:
          fragment("CASE WHEN ? <> ? THEN ? END", o.id, type(^id, :binary_id), o.username)
      }
  end

  @doc "The User's own Budgets, whatever is shared with them."
  @spec own_budgets(User.t()) :: Ecto.Query.t()
  def own_budgets(%User{id: id}), do: from(b in Budget, as: :budget, where: b.user_id == ^id)

  @doc "A Budget to change, which only its owner may."
  @spec budget!(User.t(), String.t()) :: Budget.t()
  def budget!(user, id),
    do:
      user
      |> budgets()
      |> where([budget: b], b.id == ^uuid!(id))
      |> one!()
      |> permit!(user, :change)

  @doc """
  What was said about Recurring Transactions in the Accounts the User can see. What the
  owner of a Shared one corrected is left out if it was about a Transaction that the User
  can't see now, as it may say something of that one. That one is dismissed says nothing.
  """
  @spec recurring_choices(User.t()) :: Ecto.Query.t()
  def recurring_choices(user) do
    about_hidden =
      from x in "recurring_choice_transactions",
        join: h in HiddenTransaction,
        on: h.transaction_id == x.transaction_id,
        select: x.choice_id

    from c in RecurringChoice,
      join: a in subquery(accounts(user)),
      on: a.id == c.account_id,
      where: a.user_id == ^user.id or c.dismissed or c.id not in subquery(about_hidden)
  end

  @spec account!(User.t(), String.t(), purpose) :: Account.t()
  def account!(user, id, purpose) when purpose in [:see, :change],
    do:
      user
      |> accounts()
      |> where([account: a], a.id == ^uuid!(id))
      |> one!()
      |> permit!(user, purpose)

  @doc "That an Account is shared with the User. For its owner it isn't."
  @spec share!(User.t(), String.t()) :: Share.t()
  def share!(user, account_id) do
    account = account!(user, account_id, :see)
    if may_change?(user, account), do: raise(Forbidden)
    one!(from s in Share, where: s.account_id == ^account.id and s.user_id == ^user.id)
  end

  @spec transaction!(User.t(), String.t(), purpose) :: Transaction.t()
  def transaction!(user, id, purpose) when purpose in [:see, :change],
    do:
      user
      |> transactions()
      |> where([transaction: t], t.id == ^uuid!(id))
      |> one!()
      |> permit!(user, purpose)

  @doc "Each of the Transactions with those ids, in no order."
  @spec transactions!(User.t(), [String.t()], purpose) :: [Transaction.t()]
  def transactions!(user, ids, purpose) do
    ids = ids |> Enum.map(&uuid!/1) |> Enum.uniq()
    found = user |> transactions() |> where([transaction: t], t.id in ^ids) |> Repo.all()

    if length(found) == length(ids),
      do: Enum.map(found, &permit!(&1, user, purpose)),
      else: raise(NotFound)
  end

  @doc "The receipts of the Transactions that the User can see."
  @spec receipts(User.t()) :: Ecto.Query.t()
  def receipts(user),
    do: from(r in Receipt, where: not r.removed and r.transaction_id in subquery(seen_ids(user)))

  @spec receipt!(User.t(), String.t()) :: Receipt.t()
  def receipt!(user, id), do: user |> receipts() |> where([r], r.id == ^uuid!(id)) |> one!()

  @spec category!(User.t(), String.t(), purpose) :: Category.t()
  def category!(user, id, purpose) when purpose in [:see, :change],
    do: from(c in Category, where: c.id == ^uuid!(id)) |> one!() |> permit!(user, purpose)

  # What the User can see, if they may also do with it what it is for.
  defp permit!(record, user, purpose) do
    if purpose == :see or may_change?(user, record), do: record, else: raise(Forbidden)
  end

  @doc "Whether the User may change and delete it."
  @spec may_change?(User.t(), Account.t() | Transaction.t() | Category.t() | Budget.t()) ::
          boolean
  def may_change?(%User{id: id}, %Account{} = account), do: account.user_id == id
  def may_change?(%User{id: id}, %Budget{} = budget), do: budget.user_id == id
  def may_change?(user, %Transaction{account: account}), do: may_change?(user, account)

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
