defmodule Spending.StandInSimpleFIN do
  @moduledoc """
  A stand-in for SimpleFIN Bridge, following its protocol, version 2
  (https://www.simplefin.org/protocol.html). Extend it rather than mocking
  Spending's own code.

  A test says what the banks hold, moves the clock, and changes it:

      bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
      checking = StandInSimpleFIN.add_account(app.simplefin, bank, name: "Checking", balance: "100")
      id = StandInSimpleFIN.add_transaction(app.simplefin, checking, amount: "-4.50", on: ~D[2026-06-12])
      token = StandInSimpleFIN.setup_token(app.simplefin)

  Its addresses are the real ones (`https://bridge.simplefin.org/...`), and
  Spending checks them as in a release; only the connection is made to this
  server instead (`Spending.Config`'s `test_simplefin_url`). So every request
  Spending makes, to whatever host, ends up in `requests/1`.

  It enforces the real limits, by the test's clock:

    * a setup token is claimed once, then answers 403
    * a request over more than 45 days gets an error and no Transactions
    * over 24 requests in 24 hours it warns, and over 36 it disables the access
      key for good (twice that on the first day)

  `misuse/1` lists what broke them, so a test can say that nothing did.
  """
  use GenServer
  alias Spending.TestClock

  defstruct [:pid, :clock, :url]

  @host "bridge.simplefin.org"
  @root "https://#{@host}/simplefin"
  @most_s 45 * 86_400
  @quota 24
  @disabled_above 36

  # What tests do

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  def simplefin(pid), do: GenServer.call(pid, :simplefin)

  @doc """
  Adds a bank and returns its id. Fields replace those of a protocol Connection.
  `keeps_days: 90` makes it forget what settled longer ago.
  """
  def add_bank(sf, name, fields \\ []) do
    id = unique("CON")
    host = String.replace(String.downcase(name), ~r/\W/, "") <> ".test"

    bank =
      Map.merge(
        %{
          conn_id: id,
          name: name,
          org_id: unique("ORG"),
          org_url: "https://" <> host,
          sfin_url: @root,
          keeps_days: nil,
          error: nil
        },
        Map.new(fields)
      )

    update(sf, &put_in(&1.banks[bank.conn_id], bank))
    bank.conn_id
  end

  @doc """
  Adds an account and returns its id. Its balance is `:balance`, what was in it
  before everything else, plus every settled Transaction added. Other fields
  replace those of a protocol Account, such as `:id`, `:name` or `:currency`.
  `reversed: true` is a bank that reports the balance with the other sign, so
  money owed as above zero.
  """
  def add_account(sf, bank, fields \\ []) do
    {start, fields} = Keyword.pop(fields, :balance, "0")
    {reversed, fields} = Keyword.pop(fields, :reversed, false)

    account =
      Map.merge(
        %{id: unique("ACT"), name: "Checking", conn_id: bank, currency: "USD"},
        Map.new(fields)
      )

    account = %{
      fields: account,
      start: Decimal.new(start),
      reversed: reversed,
      listed: true,
      transactions: []
    }

    update(sf, &%{&1 | accounts: &1.accounts ++ [{account.fields.id, account}]})
    account.fields.id
  end

  @doc "Replaces fields of a protocol Account, such as its `:holdings`."
  def update_account(sf, id, fields),
    do: change_account(sf, id, &%{&1 | fields: Map.merge(&1.fields, Map.new(fields))})

  @doc "Whether SimpleFIN lists the account. It leaves out one that was closed."
  def list_account(sf, id, listed), do: change_account(sf, id, &%{&1 | listed: listed})

  defp change_account(sf, id, fun) do
    update(sf, fn state ->
      accounts =
        for {account_id, account} <- state.accounts,
            do: {account_id, if(account_id == id, do: fun.(account), else: account)}

      %{state | accounts: accounts}
    end)
  end

  @doc """
  Adds a Transaction and returns its id. `:on` is the day it was made and
  settled, as banks that send no time do; else it settles now. `pending: true`
  leaves it unsettled. Other fields replace those of a protocol Transaction.
  """
  def add_transaction(sf, account, fields \\ []) do
    {on, fields} = Keyword.pop(fields, :on)
    at = if on, do: DateTime.new!(on, ~T[12:00:00]), else: TestClock.now(sf.clock)
    at = DateTime.to_unix(at)
    pending = if fields[:pending], do: %{posted: 0, transacted_at: at}, else: %{posted: at}

    transaction =
      %{id: unique("TRN"), amount: "-1.00", description: "Something"}
      |> Map.merge(pending)
      |> Map.merge(Map.new(fields))

    update_transactions(sf, account, &[transaction | &1])
    transaction.id
  end

  @doc """
  Changes fields of a Transaction, its `:id` included: a purchase that settles
  with a tip is `change_transaction(sf, account, id, id: "new", pending: false,
  posted: unix, amount: "-12.00")`.
  """
  def change_transaction(sf, account, id, fields) do
    update_transactions(sf, account, fn transactions ->
      Enum.map(transactions, &if(&1.id == id, do: Map.merge(&1, Map.new(fields)), else: &1))
    end)
  end

  @doc "A Pending one settles now, as banks do it: under a new id, which it returns. Fields replace others, such as `:amount`."
  def settle_transaction(sf, account, id, fields \\ []) do
    new = unique("TRN")
    settled = [id: new, pending: false, posted: DateTime.to_unix(TestClock.now(sf.clock))]
    change_transaction(sf, account, id, Keyword.merge(settled, fields))
    fields[:id] || new
  end

  @doc "The bank no longer reports it."
  def remove_transaction(sf, account, id),
    do: update_transactions(sf, account, &Enum.reject(&1, fn t -> t.id == id end))

  @doc """
  SimpleFIN gives the account and all in it other ids, as it may for a new setup
  token. Returns the account's. Fields replace others; `ids: :account` keeps those of
  Transactions.
  """
  def renew_ids(sf, id, fields \\ []) do
    {ids, fields} = Keyword.pop(fields, :ids, :all)
    new = fields[:id] || unique("ACT")

    update(sf, fn state ->
      accounts =
        for {account_id, account} <- state.accounts do
          if account_id == id do
            transactions =
              for t <- account.transactions,
                  do: if(ids == :all, do: %{t | id: unique("TRN")}, else: t)

            fields = account.fields |> Map.merge(Map.new(fields)) |> Map.put(:id, new)
            {new, %{account | fields: fields, transactions: transactions}}
          else
            {account_id, account}
          end
        end

      %{state | accounts: accounts}
    end)

    new
  end

  @doc "What the bank says is in the account, for comparing with what Spending shows."
  def balance(sf, account),
    do: read(sf, fn state -> state |> account(account) |> bank_balance() end)

  @doc "What everything that happened in the account comes to, Pending or settled."
  def total(sf, id) do
    read(sf, fn state ->
      for t <- account(state, id).transactions, reduce: Decimal.new(0) do
        sum -> Decimal.add(sum, Decimal.new(t.amount))
      end
    end)
  end

  @doc "The bank needs a new sign-in at SimpleFIN: it reports `message` and no new data. `nil` fixes it."
  def break_bank(sf, bank, message \\ "You must reauthenticate."),
    do: update(sf, &put_in(&1.banks[bank].error, message))

  @doc "Replaces fields of `add_bank/3`."
  def update_bank(sf, bank, fields),
    do:
      update(
        sf,
        &%{&1 | banks: Map.update!(&1.banks, bank, fn b -> Map.merge(b, Map.new(fields)) end)}
      )

  @doc """
  What a User copies from SimpleFIN. `:banks` lists what it gives access to,
  every bank there is by default.
  """
  def setup_token(sf, opts \\ []) do
    code = unique("demo") <> random()
    update(sf, &put_in(&1.tokens[code], %{claimed: false, banks: opts[:banks]}))
    Base.encode64("#{@root}/claim/#{code}")
  end

  @doc "Someone else claims a setup token first."
  def steal(sf, token) do
    code = token |> Base.decode64!() |> Path.basename()
    {200, _} = GenServer.call(sf.pid, {:run, &claim(&1, code)})
    :ok
  end

  @doc "SimpleFIN stops accepting every access key, as when the User disables it there."
  def disable_keys(sf) do
    update(sf, fn state ->
      %{state | keys: Map.new(state.keys, fn {user, key} -> {user, %{key | disabled: true}} end)}
    end)
  end

  @doc """
  The next request of that `kind` (`:claim` or `:accounts`) gets another answer.
  Several calls line up. An answer is:

    * `{status, body}`, the body sent as it is
    * `{:redirect, url}`
    * `:no_answer`, which drops the connection
    * a function, which changes the Account Set that would have been sent
  """
  def answer_next(sf, kind, answer),
    do: update(sf, &%{&1 | answers: &1.answers ++ [{kind, answer}]})

  @doc "Requests for accounts wait from now on, until `release/1`, or the next `count` of them."
  def hold(sf), do: update(sf, &%{&1 | let_through: 0})

  @doc "Lets `count` held requests through, or all from here on."
  def release(sf, count \\ :all), do: update(sf, &%{&1 | let_through: count})

  @doc """
  What reached it, oldest first: `:kind` (`:claim`, `:accounts` or `:other`),
  `:method`, `:host`, `:path` and `:params`.
  """
  def requests(sf), do: read(sf, &Enum.reverse(&1.requests))
  def requests(sf, kind), do: sf |> requests() |> Enum.filter(&(&1.kind == kind))

  @doc "The limits that were broken, as texts."
  def misuse(sf), do: read(sf, &Enum.reverse(&1.misuse))

  @doc "Every secret it gave out: setup tokens' codes, and access keys' names and passwords."
  def secrets(sf) do
    read(sf, fn state ->
      Map.keys(state.tokens) ++
        Enum.flat_map(state.keys, fn {user, key} -> [user, key.password] end)
    end)
  end

  defp update_transactions(sf, id, fun) do
    update(sf, fn state ->
      accounts =
        for {account_id, account} <- state.accounts do
          if account_id == id,
            do: {account_id, %{account | transactions: fun.(account.transactions)}},
            else: {account_id, account}
        end

      %{state | accounts: accounts}
    end)
  end

  defp account(state, id), do: state.accounts |> List.keyfind!(id, 0) |> elem(1)
  defp unique(prefix), do: "#{prefix}-#{System.unique_integer([:positive])}"
  defp random, do: Base.encode16(:crypto.strong_rand_bytes(12))

  defp update(sf, fun), do: GenServer.call(sf.pid, {:run, &{:ok, fun.(&1)}})
  defp read(sf, fun), do: GenServer.call(sf.pid, {:run, &{fun.(&1), &1}})

  # State

  @impl true
  def init(opts) do
    {:ok, server} =
      Bandit.start_link(
        plug: {__MODULE__.Server, self()},
        ip: :loopback,
        port: 0,
        startup_log: false,
        thousand_island_options: [num_acceptors: 2]
      )

    {:ok, {_, port}} = ThousandIsland.listener_info(server)

    {:ok,
     %{
       simplefin: %__MODULE__{
         pid: self(),
         clock: Keyword.fetch!(opts, :clock),
         url: "http://127.0.0.1:#{port}"
       },
       banks: %{},
       accounts: [],
       tokens: %{},
       keys: %{},
       answers: [],
       let_through: :all,
       requests: [],
       misuse: []
     }}
  end

  @impl true
  def handle_call(:simplefin, _from, state), do: {:reply, state.simplefin, state}

  def handle_call({:run, fun}, _from, state) do
    {result, state} = fun.(state)
    {:reply, result, state}
  end

  # What the server does. Each takes and returns the state.

  def log(state, request), do: {:ok, %{state | requests: [request | state.requests]}}

  @doc "The answer lined up for this kind of request, or nil."
  def take_answer(state, kind) do
    case List.keytake(state.answers, kind, 0) do
      {{_, answer}, rest} -> {answer, %{state | answers: rest}}
      nil -> {nil, state}
    end
  end

  def pass(%{let_through: :all} = state), do: {true, state}
  def pass(%{let_through: 0} = state), do: {false, state}
  def pass(state), do: {true, %{state | let_through: state.let_through - 1}}

  def claim(state, code) do
    case state.tokens[code] do
      %{claimed: false} = token ->
        user = unique("user")
        password = random()

        key = %{
          password: password,
          banks: token.banks,
          claimed_at: now(state),
          asked_at: [],
          disabled: false
        }

        state = put_in(state.tokens[code].claimed, true)
        url = String.replace(@root, "://", "://#{user}:#{password}@")
        {{200, url}, put_in(state.keys[user], key)}

      _ ->
        {{403, "Forbidden"}, misused(state, "claimed a setup token that isn't there to claim")}
    end
  end

  @doc "The Account Set for an access key, or `{status, text}`."
  def accounts(state, user, password, params) do
    case state.keys[user] do
      %{password: ^password, disabled: false} = key ->
        asked_at = [now(state) | Enum.filter(key.asked_at, &(&1 > now(state) - 86_400))]
        first_day = if now(state) - key.claimed_at < 86_400, do: 2, else: 1
        disabled = length(asked_at) > @disabled_above * first_day
        state = put_in(state.keys[user], %{key | asked_at: asked_at, disabled: disabled})

        cond do
          disabled ->
            {{403, "Forbidden"}, misused(state, "had its access key disabled")}

          length(asked_at) > @quota * first_day ->
            warned = "made too many requests in a day"
            {account_set(state, key, params, [api_error(warned)]), misused(state, warned)}

          true ->
            in_range(state, key, params)
        end

      _ ->
        {{403, "Forbidden"}, state}
    end
  end

  defp in_range(state, key, params) do
    {from, to} = range(state, params)

    if to - from > @most_s do
      error = "asked for more than 45 days"
      params = Map.put(params, "balances-only", "1")
      {account_set(state, key, params, [api_error(error)]), misused(state, error)}
    else
      {account_set(state, key, params, []), state}
    end
  end

  defp range(state, params) do
    to = if params["end-date"], do: String.to_integer(params["end-date"]), else: now(state)
    # The real one sends a few weeks to who doesn't say from when.
    from =
      if params["start-date"], do: String.to_integer(params["start-date"]), else: to - 30 * 86_400

    {from, to}
  end

  defp account_set(state, key, params, errors) do
    banks = for {id, bank} <- state.banks, key.banks == nil or id in key.banks, do: bank

    broken =
      for %{error: message} = bank when message != nil <- banks,
          do: %{code: "con.auth", msg: message, conn_id: bank.conn_id}

    accounts =
      for {_, %{listed: true} = account} <- state.accounts,
          bank = Enum.find(banks, &(&1.conn_id == account.fields.conn_id)),
          do: protocol_account(state, account, bank, params)

    %{
      errlist: errors ++ broken,
      errors: Enum.map(errors ++ broken, & &1.msg),
      connections: Enum.map(banks, &Map.drop(&1, [:error, :keeps_days])),
      accounts: accounts
    }
  end

  defp protocol_account(state, account, bank, params) do
    {from, to} = range(state, params)
    from = if days = bank.keeps_days, do: max(from, now(state) - days * 86_400), else: from

    transactions =
      for t <- account.transactions,
          bank.error == nil,
          if(t[:pending], do: params["pending"] == "1", else: t.posted >= from and t.posted < to),
          do: t

    balances = %{
      :balance => account |> bank_balance() |> Decimal.to_string(:normal),
      :"balance-date" => now(state)
    }

    answer = Map.merge(balances, account.fields)

    if params["balances-only"] == "1",
      do: answer,
      else: Map.put(answer, :transactions, Enum.sort_by(transactions, & &1.posted))
  end

  defp bank_balance(account) do
    balance =
      for t <- account.transactions, !t[:pending], reduce: account.start do
        sum -> Decimal.add(sum, Decimal.new(t.amount))
      end

    if account.reversed, do: Decimal.negate(balance), else: balance
  end

  defp api_error(message), do: %{code: "gen.api", msg: message}
  defp misused(state, how), do: %{state | misuse: [how | state.misuse]}
  defp now(state), do: DateTime.to_unix(TestClock.now(state.simplefin.clock))
end

defmodule Spending.StandInSimpleFIN.Server do
  @moduledoc false
  import Plug.Conn
  alias Spending.StandInSimpleFIN, as: SimpleFIN

  def init(pid), do: pid

  def call(conn, pid) do
    conn = conn |> fetch_query_params() |> put_private(:simplefin, pid)
    kind = kind(conn.path_info)
    [host] = get_req_header(conn, "host")

    run(
      conn,
      &SimpleFIN.log(&1, %{
        kind: kind,
        method: conn.method,
        host: host,
        path: conn.request_path,
        params: conn.query_params
      })
    )

    if kind == :accounts, do: wait(conn)

    case run(conn, &SimpleFIN.take_answer(&1, kind)) do
      nil -> answer(conn, kind, & &1)
      change when is_function(change) -> answer(conn, kind, change)
      {:redirect, url} -> conn |> put_resp_header("location", url) |> send_resp(302, "")
      # Killing the connection's process is the only way to say nothing at all.
      :no_answer -> Process.exit(self(), :kill)
      {status, body} -> send_resp(conn, status, body)
    end
  end

  defp kind(["simplefin", "claim", _]), do: :claim
  defp kind(["simplefin", "accounts"]), do: :accounts
  defp kind(_), do: :other

  defp answer(%{method: "POST"} = conn, :claim, _) do
    {status, body} = run(conn, &SimpleFIN.claim(&1, List.last(conn.path_info)))
    send_resp(conn, status, body)
  end

  defp answer(%{method: "GET"} = conn, :accounts, change) do
    {user, password} =
      with :error <- Plug.BasicAuth.parse_basic_auth(conn), do: {nil, nil}

    case run(conn, &SimpleFIN.accounts(&1, user, password, conn.query_params)) do
      {status, body} ->
        send_resp(conn, status, body)

      account_set ->
        conn
        |> put_resp_content_type("application/json")
        |> send_resp(200, Jason.encode!(change.(account_set)))
    end
  end

  defp answer(conn, _, _), do: send_resp(conn, 404, "Not Found")

  defp wait(conn) do
    unless run(conn, &SimpleFIN.pass/1) do
      Process.sleep(5)
      wait(conn)
    end
  end

  defp run(conn, fun), do: GenServer.call(conn.private.simplefin, {:run, fun})
end
