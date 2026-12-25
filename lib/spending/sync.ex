defmodule Spending.Sync do
  @moduledoc """
  Brings in what SimpleFIN has for one SimpleFIN Connection. `Spending.Sync.Schedule`
  starts one every six hours, and `Spending.Connections.sync_now/2` when a User asks.

  The first sync walks back from now, a request at a time, until three in a row
  hold no settled Transaction or a year is reached. It keeps how far it came, so
  a stop or a failure makes it carry on from there.

  A later one first asks for the latest days: from five before the time up to
  which every Account is complete (`complete_until`), and at most what one request
  may cover. That says which banks work. Only for Accounts of those that are
  further behind does it then walk forward through what is missing, so a broken
  bank costs no extra requests.

  An Account moves on only by an answer that is complete for it: it is there, no
  error is about it, and it isn't without what was there before. Else the same
  days are asked for again next time. What SimpleFIN no longer has is kept in the
  Account's `gaps`.

  Each Account is saved by itself, by the plan of `Spending.Matching`, which says
  what settled, what is a duplicate and what was dropped. Saving the same answer
  again changes nothing. `Spending.SameAccounts` says which Account each is, so that
  a new Connection carries on in those of an earlier one.
  """
  # When to try again is up to `next_sync_at`, on Spending's own clock.
  use Oban.Worker,
    queue: :sync,
    max_attempts: 1,
    unique: [period: :infinity, states: :incomplete]

  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Query
  require Logger

  alias Spending.{
    Account,
    AccountGuess,
    Alerts,
    Balance,
    Categorizing,
    Clock,
    Connection,
    Connections,
    Duplicates,
    Gaps,
    Hiding,
    Holding,
    Jobs,
    Matching,
    Merchant,
    PossibleDuplicate,
    Repo,
    SameAccounts,
    SimpleFIN,
    TimeZone,
    Transaction
  }

  @every_s 6 * 3600
  @day_s 86_400
  # SimpleFIN allows 24 a day.
  @most_requests 20
  @history_days 365
  @most_empty 3
  @overlap_days Gaps.overlap_days()

  @doc "When the Connection may next ask SimpleFIN for something, or nil if it may now."
  def possible_at(connection) do
    case Enum.at(recent(connection), @most_requests - 1) do
      nil -> nil
      time -> DateTime.add(time, @day_s)
    end
  end

  defp recent(connection) do
    day_ago = DateTime.add(Clock.now(), -@day_s)
    Enum.filter(connection.requested_at, &DateTime.after?(&1, day_ago))
  end

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"connection_id" => id}} = job) do
    connection = Repo.get(Connection, id)

    cond do
      # Its User was deleted, or disconnected.
      connection == nil -> Jobs.forget(job)
      # Unless another did it since this job was added. One cut short is still `syncing`.
      connection.syncing || due?(connection) -> run(connection)
      true -> :ok
    end

    :ok
  end

  defp due?(connection), do: not DateTime.after?(connection.next_sync_at, Clock.now())

  defp run(connection) do
    failures = connection.failures + 1

    # Now, so that a crash can't make it ask again and again.
    connection =
      remember(connection, syncing: true, failures: failures, next_sync_at: retry_at(failures))

    {result, connection} =
      case Connection.access_key(connection) do
        {:ok, key} when connection.first_synced_at == nil -> walk_back(connection, key, 0)
        {:ok, key} -> catch_up(connection, key)
        # The secret is another one than it was encrypted with.
        :error -> {:refused, connection}
      end

    remember(connection, [syncing: false] ++ outcome(result, connection))
    Jobs.insert(Alerts.Check.new(%{user_id: connection.user_id}))
  rescue
    error ->
      # Whatever it was that it could no longer save
      if Repo.get(Connection, connection.id) == nil,
        do: Logger.info("a sync stopped, as its User disconnected or was deleted"),
        else: stopped(connection, error, __STACKTRACE__)
  end

  defp stopped(connection, error, stacktrace) do
    # Its text may hold money data.
    Logger.error("a sync stopped: #{inspect(error.__struct__)}")
    Repo.update_all(from(c in Connection, where: c.id == ^connection.id), set: [syncing: false])
    Connections.changed(connection)
    reraise error, stacktrace
  end

  defp outcome(:ok, connection),
    do: [problem: nil, failures: 0, next_sync_at: regular(connection)]

  defp outcome(:used_up, connection),
    do: [failures: 0, next_sync_at: possible_at(connection) || Clock.now()]

  defp outcome(:unavailable, connection) do
    next = Enum.min([retry_at(connection.failures), regular(connection)], DateTime)
    [problem: :unavailable, next_sync_at: next]
  end

  defp outcome(problem, connection),
    do: [problem: problem, failures: 0, next_sync_at: regular(connection)]

  # After 1, 4, 16 and 64 minutes, then 6 hours.
  defp retry_at(failures),
    do: DateTime.add(Clock.now(), min(60 * 4 ** min(failures - 1, 5), @every_s))

  # Every six hours at a minute of its own, as SimpleFIN asks. Ids are random.
  defp regular(connection) do
    now = DateTime.to_unix(Clock.now())
    offset = 60 * :erlang.phash2(connection.id, div(@every_s, 60))
    next = now - Integer.mod(now - offset, @every_s) + @every_s
    DateTime.from_unix!(next * 1_000_000, :microsecond)
  end

  # The first sync

  defp walk_back(connection, key, empty) do
    to = connection.history_from || tomorrow()
    oldest = DateTime.add(connection.inserted_at, -@history_days, :day)

    if (empty >= @most_empty and not in_a_gap?(connection, to)) or
         not DateTime.after?(to, oldest) do
      {:ok, remember(connection, first_synced_at: Clock.now())}
    else
      from = latest(DateTime.add(to, -SimpleFIN.most_days(), :day), oldest)
      first = connection.history_from == nil

      with {:ok, answer, connection} <- ask(connection, key, from, to) do
        {connection, came} =
          take(connection, answer, {from, to}, if(first, do: [], else: connection.errors))

        now = Clock.now()

        for {account, complete, first_posted} <- came do
          account = put(account, gaps: Gaps.narrow(account.gaps, first_posted))
          # From an earlier Connection. Until this one went on from there, later syncs do.
          earlier = account.complete_until && older_than?(account, connection)

          cond do
            not complete and earlier -> account
            not complete -> put(account, complete_until: nil)
            first and Gaps.partial?(account, first_posted, now) -> account
            first -> carry_on(account, first_posted, now)
            true -> account
          end
        end

        connection = remember(connection, history_from: from, problem: nil)
        walk_back(connection, key, if(settled?(answer), do: 0, else: empty + 1))
      end
    end
  end

  defp older_than?(account, connection),
    do: DateTime.before?(account.complete_until, connection.inserted_at)

  # What came with the latest days. Those before may still fill what seems to be missing.
  defp carry_on(account, first_posted, now) do
    gaps = Gaps.after_reconnecting(account, first_posted, now, now)
    put(account, complete_until: now, synced_at: now, gaps: gaps)
  end

  # Whether what an Account seems to lack may still be there, further back.
  defp in_a_gap?(connection, to) do
    connection
    |> accounts()
    |> Enum.flat_map(& &1.gaps)
    |> Enum.any?(&DateTime.before?(DateTime.add(&1.from, -@overlap_days, :day), to))
  end

  defp settled?(answer),
    do: Enum.any?(answer.accounts, fn a -> Enum.any?(a.transactions, &(not &1.pending)) end)

  # Later ones

  defp catch_up(connection, key) do
    to = tomorrow()
    earliest = DateTime.add(to, -SimpleFIN.most_days(), :day)

    from =
      connection
      |> accounts()
      |> Enum.flat_map(&[start(&1), pending_since(&1)])
      |> Enum.reject(&is_nil/1)
      |> Enum.min(DateTime, fn -> earliest end)
      |> latest(earliest)

    with {:ok, answer, connection} <- ask(connection, key, from, to) do
      {connection, came} = take(connection, answer, {from, to}, [])
      connection = remember(connection, problem: nil)
      working = for {account, true, first} <- came, do: {account, first}

      {behind, close} =
        Enum.split_with(working, fn {account, _} -> DateTime.before?(start(account), from) end)

      connection = Enum.reduce(close, connection, &finish/2)

      behind = for {account, first} <- behind, do: {account, start(account), first}
      fill(connection, key, behind, from)
    end
  end

  # From five days before it was last complete. What a new Account has is brought in from a year ago.
  defp start(account) do
    year_ago = DateTime.add(Clock.now(), -@history_days, :day)

    if account.complete_until,
      do: latest(DateTime.add(account.complete_until, -@overlap_days, :day), year_ago),
      else: year_ago
  end

  # One settles at its own date or later. An older one than the latest days can hold
  # was open all that time, so what settled it would have come with an earlier sync.
  defp pending_since(account) do
    Repo.one(
      from t in Transaction,
        where: t.account_id == ^account.id and t.pending and is_nil(t.dropped_at),
        select:
          type(
            min(coalesce(t.transacted_at, coalesce(t.posted_at, t.inserted_at))),
            :utc_datetime_usec
          )
    )
  end

  # `behind` is `{account, from when it is still to be asked for, the first that came of the latest days}`.
  defp fill(connection, _key, [], _until), do: {:ok, connection}

  defp fill(connection, key, behind, until) do
    from = behind |> Enum.map(&elem(&1, 1)) |> Enum.min(DateTime)

    if DateTime.before?(from, until) do
      to = Enum.min([DateTime.add(from, SimpleFIN.most_days(), :day), until], DateTime)

      with {:ok, answer, connection} <- ask(connection, key, from, to) do
        {connection, came} = take(connection, answer, {from, to}, connection.errors)
        came = Map.new(came, fn {account, complete, first} -> {account.id, {complete, first}} end)

        behind =
          Enum.flat_map(behind, fn {account, start, latest} = entry ->
            case came[account.id] do
              {true, first} ->
                if DateTime.before?(start, to),
                  do: [{advance(account, first, to, start, Clock.now()), to, latest}],
                  else: [entry]

              # The next sync carries on from here.
              _ ->
                []
            end
          end)

        fill(connection, key, behind, until)
      end
    else
      now = Clock.now()
      for {account, start, first} <- behind, do: advance(account, first, now, start, now)
      {:ok, connection}
    end
  end

  # An Account of which the latest days hold all that was missing. If they lack
  # what is known to be there, the answer was only a part.
  defp finish({account, first}, connection) do
    now = Clock.now()

    if Gaps.partial?(account, first, now) do
      message =
        gettext(
          "The last answer about %{account} left out Transactions that were there before. Spending asks for them again.",
          account: Account.name(account)
        )

      add_error(connection, "own.partial", account.source_id, message)
    else
      advance(account, first, now, start(account), now)
      connection
    end
  end

  # It is complete up to `to`, but for what can't be had any more. `start` is from
  # when it was asked for: at the start of a gap that is not where it was complete, but
  # five days before, which show whether the bank still has them, or a year ago.
  #
  # Where a walk was cut short, `complete_until` lies before `synced_at`, and the bank
  # has already shown that it goes back that far.
  defp advance(account, first, to, start, now) do
    since = account.complete_until
    beginning = since != nil and DateTime.compare(start, since) != :eq
    until = first || to
    known = Gaps.narrow(account.gaps, first)

    gaps =
      cond do
        # What was before the Account came here is no gap.
        not Gaps.late?(account, first) or DateTime.before?(since, account.inserted_at) ->
          known

        beginning and
            (Gaps.lacking?(account, first) or
               (account.synced_at == since and Gaps.forgotten?(since, now))) ->
          Gaps.add(known, since, until)

        not beginning and match?(%{to: ^since}, List.last(known)) ->
          List.update_at(known, -1, &%{&1 | to: until})

        true ->
          known
      end

    account
    |> put(complete_until: to, synced_at: now, gaps: gaps)
  end

  # Asking and saving

  defp ask(connection, key, from, to) do
    if possible_at(connection) do
      {:used_up, connection}
    else
      # Counted first: it counts for SimpleFIN whatever comes of it.
      connection = remember(connection, requested_at: [Clock.now() | recent(connection)])

      case SimpleFIN.accounts(key, from, to) do
        {:ok, answer} -> {:ok, answer, connection}
        {:error, problem} -> {problem, connection}
      end
    end
  end

  # Saves an answer about the days in `range`, with its errors after those given.
  # Returns each Account the Connection feeds, whether the answer is complete for
  # it, and when the first settled Transaction in it was posted.
  defp take(connection, answer, range, errors) do
    new = for error <- answer.errors, do: Map.new(error, fn {k, v} -> {"#{k}", v} end)
    here = MapSet.new(answer.accounts, & &1.id)

    saved =
      Hiding.telling(connection.user_id, Clock.now(), fn ->
        saved =
          for source <- answer.accounts, into: %{} do
            {source.id,
             {save(connection, source, range, new, here), first_posted(source.transactions)}}
          end

        recognize(connection, here, range, new)
        Categorizing.run(connection.user_id)
        saved
      end)

    kept_away = SameAccounts.kept_away(connection, for(%{"account_id" => id} <- new, do: id))
    new = Enum.reject(new, &(&1["account_id"] in kept_away))

    unsaved =
      for source <- answer.accounts, {:error, _} <- [elem(saved[source.id], 0)] do
        message =
          gettext("Spending couldn't save what came for %{account}. It tries again.",
            account: source.name
          )

        own_error("own.unsaved", source.id, message)
      end

    new = new ++ unsaved
    accounts = accounts(connection)

    left_out =
      for account <- accounts,
          not is_map_key(saved, account.source_id),
          not Enum.any?(new, &Connection.error_about?(&1, account)) do
        message =
          gettext("The last answer had nothing about %{account}.", account: Account.name(account))

        own_error("own.missing", account.source_id, message)
      end

    new = new ++ left_out

    came =
      for account <- accounts do
        {_, first} = Map.get(saved, account.source_id, {nil, nil})
        {account, not Enum.any?(new, &Connection.error_about?(&1, account)), first}
      end

    {remember(connection, errors: Enum.uniq(errors ++ new)), came}
  end

  # The first sync goes back from now, a later one forward to the latest days, which it has.
  defp recognize(connection, here, {from, to}, errors) do
    first = connection.first_synced_at == nil
    covers = if first or DateTime.after?(to, Clock.now()), do: from
    SameAccounts.recognize(connection, here, errors, covers)
  rescue
    # They stay apart, and the next answer is looked at again.
    error ->
      Logger.warning("Accounts weren't compared: #{inspect(error.__struct__)}")
  end

  defp first_posted(transactions) do
    transactions
    |> Enum.reject(& &1.pending)
    |> Enum.map(& &1.posted_at)
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp add_error(connection, code, source_id, message),
    do: remember(connection, errors: connection.errors ++ [own_error(code, source_id, message)])

  defp own_error(code, source_id, message),
    do: %{"code" => code, "message" => message, "account_id" => source_id}

  # Of one that is closed nothing is expected, unless SimpleFIN has it after all.
  defp accounts(connection),
    do:
      Repo.all(
        from a in Account,
          where: a.simplefin_connection_id == ^connection.id and not a.closed,
          order_by: [a.inserted_at, a.id]
      )

  defp put(account, changes) do
    {gaps, changes} = Keyword.pop(changes, :gaps, account.gaps)

    account
    |> Ecto.Changeset.change(changes)
    |> Ecto.Changeset.put_embed(:gaps, gaps)
    |> while_fed(account)
  end

  # Meanwhile its User may have deleted or disconnected it, or have been deleted: then it
  # stays as it is.
  defp while_fed(changeset, %{simplefin_connection_id: "" <> id}) do
    %{changeset | filters: Map.put(changeset.filters, :simplefin_connection_id, id)}
    |> Repo.update!(allow_stale: true)
  end

  defp remember(connection, changes) do
    connection = connection |> Ecto.Changeset.change(changes) |> Repo.update!()
    Connections.changed(connection)
    connection
  end

  # Banks' clocks and days differ, so requests go on a day ahead.
  defp tomorrow, do: DateTime.add(Clock.now(), 1, :day)
  defp latest(a, b), do: Enum.max([a, b], DateTime)

  defp save(connection, source, range, errors, here) do
    Repo.transaction(fn ->
      zone = TimeZone.lock(connection.user_id)

      if SameAccounts.claim(connection, source.id, here) == :ok,
        do: save_claimed(connection, source, range, errors, zone)
    end)
  rescue
    # Its own transaction is undone. Without the error's text, which may hold money data.
    error ->
      Logger.warning("an Account from SimpleFIN wasn't saved: #{inspect(error.__struct__)}")
      {:error, :unsaved}
  end

  defp save_claimed(connection, source, range, errors, zone) do
    now = Clock.now()
    before = AccountGuess.before(connection, source)

    account =
      Repo.insert!(
        %Account{
          user_id: connection.user_id,
          simplefin_connection_id: connection.id,
          source_id: source.id,
          source_connection_id: source.connection_id,
          name: source.name,
          currency: source.currency,
          institution: source.institution,
          reported_balance: source.balance,
          balance_at: source.balance_at || now,
          inserted_at: now
        },
        on_conflict:
          from(a in Account,
            update: [
              set: [
                name: fragment("EXCLUDED.name"),
                institution: fragment("COALESCE(EXCLUDED.institution, ?)", a.institution),
                source_connection_id:
                  fragment("COALESCE(EXCLUDED.source_connection_id, ?)", a.source_connection_id),
                reported_balance: fragment("EXCLUDED.reported_balance"),
                balance_at: fragment("EXCLUDED.balance_at"),
                closed: false
              ]
            ]
          ),
        conflict_target: [:simplefin_connection_id, :source_id],
        returning: [:id, :source_connection_id, :complete_until]
      )

    Balance.record(account.id, source.balance, now)

    rows = Enum.map(source.transactions, &row(&1, account.id, zone, now))
    answer = answer(connection, account, range, errors, first_posted(source.transactions))
    # What an answer with errors lacks may still be there.
    if source.holdings && answer.complete, do: Holding.replace(account.id, source.holdings)
    {stored, pairs} = stored(account, rows, answer.expected)
    answer = Map.put(answer, :worked_on, Duplicates.worked_on(stored))
    carry_out(Matching.plan(stored, pairs, rows, answer), now)

    AccountGuess.learn(account.id, before, source)
  end

  # What an answer about these days, with these errors, can say about the Account.
  defp answer(connection, account, {from, to}, errors, first_posted) do
    now = Clock.now()
    since = account.complete_until
    # What was there before may come under new ids, as far back as the bank still goes.
    renewed = connection.first_synced_at == nil or since == nil

    # Else, what banks still had at the last sync, they have now.
    first =
      if renewed,
        do: first_posted && latest(first_posted, from),
        else: latest(DateTime.add(since, -@overlap_days, :day), from)

    %{
      complete: not Enum.any?(errors, &Connection.error_about?(&1, account)),
      latest:
        since != nil and DateTime.after?(to, now) and not DateTime.before?(start(account), from),
      expected: if(first && DateTime.before?(first, to), do: {first, to})
    }
  end

  # What `Matching.plan/4` needs of what is stored
  defp stored(account, rows, expected) do
    ids = Enum.map(rows, & &1.source_id)

    pairs =
      Repo.all(from [d, gone: g] in Duplicates.there(), where: g.account_id == ^account.id)

    paired = Enum.flat_map(pairs, &[&1.gone_id, &1.came_id])
    needed = dynamic([t], t.pending or t.source_id in ^ids or t.id in ^paired)

    needed =
      if expected do
        {from, to} = expected

        dynamic(
          [t],
          ^needed or (is_nil(t.dropped_at) and t.posted_at >= ^from and t.posted_at < ^to)
        )
      else
        needed
      end

    {Repo.all(
       from t in Transaction,
         where: t.account_id == ^account.id,
         where: ^needed,
         preload: :edit
     ), pairs}
  end

  @doc "Does what `Spending.Matching.plan/4` decided."
  def carry_out(plan, now) do
    for {gone, came} <- plan.merge, do: Duplicates.merge(gone, came)

    for {id, row} <- plan.replace do
      # Without a time from the bank, the day it was first seen stays.
      dated = row.transacted_at || row.posted_at
      said = Map.drop(row, [:id, :account_id, :inserted_at] ++ if(dated, do: [], else: [:date]))
      Repo.update_all(from(t in Transaction, where: t.id == ^id), set: Map.to_list(said))
      Duplicates.forget(id)
    end

    for rows <- Enum.chunk_every(plan.save, 1000) do
      Repo.insert_all(Transaction, rows,
        on_conflict: replace(),
        conflict_target: [:account_id, :source_id]
      )
    end

    # The bank may have taken it away before.
    gone = for {gone, _} <- plan.ask, do: gone
    Repo.update_all(from(t in Transaction, where: t.id in ^gone), set: [dropped_at: nil])
    asked = for {gone, came} <- plan.ask, do: %{gone_id: gone, came_id: came, answered: false}
    Repo.insert_all(PossibleDuplicate, asked, on_conflict: :nothing)

    Repo.delete_all(
      from d in PossibleDuplicate, where: d.gone_id in ^plan.present and not d.answered
    )

    Repo.update_all(from(t in Transaction, where: t.id in ^plan.drop), set: [dropped_at: now])
    Hiding.hide(plan.hide)
  end

  # Without a time from the bank, the day it was first seen stays.
  defp replace do
    from t in Transaction,
      update: [
        set: [
          date:
            fragment(
              "CASE WHEN COALESCE(EXCLUDED.transacted_at, EXCLUDED.posted_at) IS NULL THEN ? ELSE EXCLUDED.date END",
              t.date
            ),
          amount: fragment("EXCLUDED.amount"),
          description: fragment("EXCLUDED.description"),
          merchant: fragment("EXCLUDED.merchant"),
          pending: fragment("EXCLUDED.pending"),
          posted_at: fragment("EXCLUDED.posted_at"),
          transacted_at: fragment("EXCLUDED.transacted_at"),
          dropped_at: nil,
          duplicate_of_id: nil
        ]
      ]
  end

  defp row(transaction, account_id, zone, now) do
    times = %{
      transacted_at: transaction.transacted_at,
      posted_at: transaction.posted_at,
      inserted_at: now
    }

    Map.merge(times, %{
      id: Ecto.UUID.generate(),
      account_id: account_id,
      source_id: transaction.id,
      date: TimeZone.day(times, zone),
      amount: transaction.amount,
      description: transaction.description,
      merchant: Merchant.name(transaction.payee || transaction.description),
      pending: transaction.pending,
      dropped_at: nil
    })
  end
end
