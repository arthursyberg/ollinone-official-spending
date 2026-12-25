defmodule Spending.Updates do
  @moduledoc """
  Keeps open pages current. Whoever changes something calls `changed/1` once that is
  committed; a page calls `subscribe/1` before it reads anything and gets `:updated`
  when it should load again (`SpendingWeb.Auth` does both for every page).

  Each User with an open page has one process here. It waits a moment after a change
  (`updates_wait_ms`), so that a sync that saves thousands of Transactions makes a page
  load again now and then, and not for each.

  A User's own pages are told of any change of theirs. What another User changed is told
  only if this one sees something else now, in what is shared with them. That an update
  came would tell that something happened, so whatever they can't see, such as a Hidden
  Transaction, must not cause one. For the same reason these cause none by themselves,
  and are only current again with the next update: the balance of a Shared Account, which
  has what is Hidden in it, when it was updated, and what a Shared Budget comes to, which
  has what is in Private Accounts in it.

  So what `seen/1` reads must all come from `Spending.Access`, and **every change to what
  it reads must call `changed/1`**: else the next change that this User can't see would be
  what tells them. `Spending.Categorizing.run/1` does it for what changes Transactions.
  """
  use GenServer, restart: :temporary
  import Ecto.Query
  import Spending.Find, only: [called: 2]
  require Logger
  alias Spending.{Access, Instance, Repo, User}

  # The rows of a query as one number, whatever their order. Each has an id in it.
  defmacrop digest(fields) do
    row = Enum.map_join(fields, ", ", fn _ -> "?" end)

    quote do
      fragment(
        unquote("COALESCE(bit_xor(hashtextextended(ROW(#{row})::text, 0)), 0)"),
        unquote_splicing(fields)
      )
    end
  end

  # How long it stays once the last page is gone, as the next one often comes at once
  @linger_ms 30_000

  @doc "The supervisor of these processes, for `Spending.Instance`."
  def child_spec(instance) do
    %{
      id: __MODULE__,
      type: :supervisor,
      start:
        {DynamicSupervisor, :start_link, [[name: name(instance, :all), strategy: :one_for_one]]}
    }
  end

  @doc "This process, an open page of the User, gets `:updated` from here on."
  @spec subscribe(User.t()) :: :ok
  def subscribe(user) do
    instance = Instance.current()

    child = %{
      id: user.id,
      restart: :temporary,
      start: {GenServer, :start_link, [__MODULE__, user, [name: name(instance, user.id)]]}
    }

    pid =
      case DynamicSupervisor.start_child(name(instance, :all), child) do
        {:ok, pid} -> pid
        {:error, {:already_started, pid}} -> pid
      end

    GenServer.call(pid, :subscribe, :infinity)
  catch
    # It was just about to end.
    :exit, {reason, {GenServer, :call, _}} when reason in [:noproc, :normal] -> subscribe(user)
  end

  @doc """
  Something of the User with that id has changed and is committed, or with `:everyone`,
  something of the whole household. With nil, only what somebody can see may have. The
  page that calls this is left to load again by itself.
  """
  @spec changed(String.t() | :everyone | nil) :: :ok
  def changed(user_id) do
    message = {:changed, user_id, self()}
    Phoenix.PubSub.broadcast(Spending.PubSub, topic(Instance.current()), message)
  end

  defp topic(instance), do: "updates:#{inspect(instance.repo)}"

  defp name(instance, key),
    do: {:via, Registry, {Spending.Registry, {__MODULE__, instance.repo, key}}}

  # `seen` is nil while it isn't known, which it needn't be without pages. `by` has the
  # processes that changed something of this User's since the pages were told, and
  # `waiting` says that they soon are.

  @impl true
  def init(user) do
    # Before it looks, so that no change is missed.
    Phoenix.PubSub.subscribe(Spending.PubSub, topic(Instance.current()))
    {:ok, %{user: user, pages: %{}, seen: nil, by: MapSet.new(), waiting: false}}
  end

  @impl true
  def handle_call(:subscribe, {page, _}, state) do
    state = %{state | seen: state.seen || seen(state.user)}
    {:reply, :ok, put_in(state.pages[Process.monitor(page)], page)}
  end

  @impl true
  def handle_info({:changed, _, _}, %{pages: pages} = state) when pages == %{},
    do: {:noreply, %{state | seen: nil}}

  def handle_info({:changed, user_id, by}, state) do
    own = user_id in [state.user.id, :everyone]
    state = if own, do: update_in(state.by, &MapSet.put(&1, by)), else: state
    {:noreply, wait(state)}
  end

  def handle_info(:look, state), do: {:noreply, look(%{state | waiting: false})}

  def handle_info({:DOWN, ref, :process, _, _}, state) do
    {_, state} = pop_in(state.pages[ref])
    if state.pages == %{}, do: Process.send_after(self(), :end, @linger_ms)
    {:noreply, state}
  end

  def handle_info(:end, state),
    do: if(state.pages == %{}, do: {:stop, :normal, state}, else: {:noreply, state})

  defp wait(%{waiting: true} = state), do: state

  defp wait(state) do
    Process.send_after(self(), :look, Instance.current().config.updates_wait_ms)
    %{state | waiting: true}
  end

  # All pages may have gone meanwhile.
  defp look(%{pages: pages} = state) when pages == %{},
    do: %{state | seen: nil, by: MapSet.new()}

  defp look(state) do
    seen = seen(state.user)

    for {_, page} <- state.pages,
        seen != state.seen or Enum.any?(state.by, &(&1 != page)),
        do: send(page, :updated)

    %{state | seen: seen, by: MapSet.new()}
  rescue
    # The database is away. It looks again.
    error ->
      Logger.warning("could not look for what changed: #{inspect(error.__struct__)}")
      wait(state)
  end

  # What the User sees of what is shared with them, as a digest. Nothing in it may
  # depend on what they can't see, nor on the time.
  defp seen(user) do
    accounts =
      Repo.all(
        from [account: a] in Access.accounts(user),
          # Also those of a Deleted User, which have none
          where: is_nil(a.user_id) or a.user_id != ^user.id,
          order_by: a.id
      )

    accounts =
      for a <- accounts do
        connected = a.simplefin_connection_id != nil
        balance = Decimal.normalize(a.starting_balance)
        {a.id, a.name, a.chosen_kind, a.currency, a.institution, a.shared_by, balance, connected}
      end

    budgets =
      from([budget: b] in Access.budgets(user),
        where: b.user_id != ^user.id,
        order_by: b.id
      )
      |> Repo.all()
      |> Enum.map(&{&1.id, &1.name, &1.shared_by})

    transactions = if accounts == [], do: [], else: transactions(user)
    :erlang.md5(:erlang.term_to_binary({accounts, budgets, transactions}))
  end

  # PostgreSQL adds them up, as there may be tens of thousands.
  defp transactions(user) do
    shared =
      from [transaction: t, account: a, edit: e] in exclude(Access.transactions(user), :preload),
        where: is_nil(a.user_id) or a.user_id != ^user.id

    ids = select(shared, [transaction: t], t.id)

    choices =
      from c in Access.recurring_choices(user),
        join: a in subquery(Access.accounts(user)),
        on: a.id == c.account_id,
        where: is_nil(a.user_id) or a.user_id != ^user.id

    [
      select(
        shared,
        [transaction: t, edit: e],
        digest([
          t.id,
          t.account_id,
          t.date,
          t.amount,
          t.pending,
          called(t, e),
          coalesce(e.tags, t.tags_by_rule),
          e.note
        ])
      ),
      from(p in Access.parts(user),
        where: p.transaction_id in subquery(ids),
        select: digest([p.transaction_id, p.position, p.category_id, p.amount])
      ),
      from(x in Access.transfers(user),
        where: x.transaction_id in subquery(ids),
        select: digest([x.transaction_id, x.other_id])
      ),
      from(r in Access.refunds(user),
        where: r.refund_id in subquery(ids),
        select: digest([r.refund_id, r.purchase_id])
      ),
      from(r in Access.receipts(user),
        where: r.transaction_id in subquery(ids),
        select: digest([r.id, r.transaction_id])
      ),
      select(choices, [c], digest([c.id, c.dismissed, c.name, c.cadence, c.amount, c.date]))
    ]
    |> Enum.map(&Repo.one!/1)
  end
end
