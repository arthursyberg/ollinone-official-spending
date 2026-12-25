defmodule Spending.SimpleFIN do
  @moduledoc """
  The only code that talks to SimpleFIN, by version 2 of its protocol
  (https://www.simplefin.org/protocol.html). It changes nothing in Spending.

  Whatever comes in is untrusted. A setup token is an address in disguise, so
  requests go only to SimpleFIN's own hosts, over HTTPS, and follow a redirect
  only within the same host. Texts are cleaned, and an Account or Transaction
  that makes no sense is left out.

  Setup tokens and access keys are secrets: they come wrapped, so that no log or
  error can show them, and nothing here puts an address or an answer in one.
  """
  use Gettext, backend: SpendingWeb.Gettext
  require Logger
  alias Spending.Instance

  defmodule SetupToken do
    @moduledoc "What a User pastes: works once, for an access key."
    @derive {Inspect, only: []}
    @enforce_keys [:url]
    defstruct [:url]
    @type t :: %__MODULE__{}
  end

  defmodule AccessKey do
    @moduledoc "Reads everything the User connected at SimpleFIN. An address with a name and password in it."
    @derive {Inspect, only: []}
    @enforce_keys [:url]
    defstruct [:url]
    @type t :: %__MODULE__{}
  end

  # The docs allow 90, but the service objects above 45.
  @most_days 45
  @domain "simplefin.org"
  @most_redirects 5
  @timeout_ms 60_000

  @type account_set :: %{accounts: [account], errors: [error]}
  @type account :: %{
          id: String.t(),
          name: String.t(),
          institution: String.t() | nil,
          connection_id: String.t() | nil,
          currency: String.t(),
          balance: Decimal.t(),
          balance_at: DateTime.t() | nil,
          holdings: boolean,
          transactions: [transaction]
        }
  @type transaction :: %{
          id: String.t(),
          amount: Decimal.t(),
          description: String.t(),
          payee: String.t() | nil,
          pending: boolean,
          posted_at: DateTime.t() | nil,
          transacted_at: DateTime.t() | nil
        }
  @typedoc """
  What is wrong, for the User to read. The ids say with what, if anything. The
  codes are SimpleFIN's, or start with `own.` for what Spending noticed itself.
  """
  @type error :: %{
          code: String.t(),
          message: String.t(),
          institution: String.t() | nil,
          connection_id: String.t() | nil,
          account_id: String.t() | nil
        }

  @doc "Where a User gets a setup token."
  def create_url, do: "https://bridge.#{@domain}/simplefin/create"

  @doc "Where a User looks after their banks."
  def manage_url, do: "https://bridge.#{@domain}/"

  @doc "The most days one request may cover."
  def most_days, do: @most_days

  @doc "Reads what a User pasted, without asking SimpleFIN."
  @spec read_token(String.t()) :: {:ok, SetupToken.t()} | :error
  def read_token(text) do
    with {:ok, url} <- text |> String.replace(~r/\s/u, "") |> Base.decode64(padding: false),
         {:ok, %URI{userinfo: nil}} <- own_url(url) do
      {:ok, %SetupToken{url: url}}
    else
      _ -> :error
    end
  end

  @doc """
  Trades a setup token for an access key. `:refused` means it isn't there to
  claim: never was, or someone has claimed it.
  """
  @spec claim(SetupToken.t()) ::
          {:ok, AccessKey.t()} | {:error, :refused | :unknown | :unavailable}
  def claim(%SetupToken{url: url}) do
    {:ok, uri} = own_url(url)

    with {:ok, 200, body} <- request(:post, uri, nil),
         url = String.trim(body),
         {:ok, %URI{userinfo: "" <> _}} <- own_url(url) do
      {:ok, %AccessKey{url: url}}
    else
      {:ok, 403, _} -> {:error, :refused}
      {:ok, status, _} when status in [400, 404, 410] -> {:error, :unknown}
      other -> unavailable("claim", other)
    end
  end

  @doc """
  Everything the key gives access to, Pending Transactions included, with the
  settled ones from `from` up to but not including `to`. `:refused` means the key
  no longer works, `:unpaid` that SimpleFIN wants to be paid first.
  """
  @spec accounts(AccessKey.t(), DateTime.t(), DateTime.t()) ::
          {:ok, account_set} | {:error, :refused | :unpaid | :unavailable}
  def accounts(%AccessKey{url: url}, from, to) do
    if DateTime.diff(to, from) > @most_days * 86_400,
      do: raise(ArgumentError, "a request covers at most #{@most_days} days")

    {:ok, uri} = own_url(url)

    query =
      URI.encode_query(
        version: 2,
        pending: 1,
        "start-date": DateTime.to_unix(from),
        "end-date": DateTime.to_unix(to)
      )

    address = %{
      uri
      | userinfo: nil,
        path: String.trim_trailing(uri.path || "", "/") <> "/accounts",
        query: query
    }

    with {:ok, 200, body} <- request(:get, address, URI.decode(uri.userinfo)),
         {:ok, %{"accounts" => accounts} = answer} when is_list(accounts) <- Jason.decode(body) do
      {:ok, read(answer)}
    else
      {:ok, 402, _} -> {:error, :unpaid}
      {:ok, 403, _} -> {:error, :refused}
      other -> unavailable("accounts", other)
    end
  end

  # Requests

  defp own_url(url) do
    with true <- String.printable?(url),
         {:ok, %URI{scheme: "https", port: 443, host: "" <> host} = uri} <- URI.new(url),
         host = String.downcase(host),
         true <- host == @domain or String.ends_with?(host, "." <> @domain) do
      {:ok, %{uri | host: host}}
    else
      _ -> :error
    end
  end

  defp request(method, uri, auth, redirects \\ 0) do
    {url, headers} = address(uri)

    options = [
      method: method,
      url: url,
      headers: headers,
      auth: auth && {:basic, auth},
      body: if(method == :post, do: ""),
      # Each request counts toward the day's, so whoever asks decides about another.
      retry: false,
      redirect: false,
      decode_body: false,
      receive_timeout: @timeout_ms
    ]

    case Req.request(options) do
      {:ok, %{status: status} = response} when status in [301, 302, 303, 307, 308] ->
        with [location | _] <- Req.Response.get_header(response, "location"),
             {:ok, next} <- same_host(uri, location),
             true <- redirects < @most_redirects do
          request(if(status == 303, do: :get, else: method), next, auth, redirects + 1)
        else
          _ -> {:error, :redirect}
        end

      {:ok, response} ->
        {:ok, response.status, response.body}

      {:error, error} ->
        {:error, error}
    end
  end

  defp same_host(%URI{host: host} = uri, location) do
    with {:ok, location} <- URI.new(location),
         {:ok, %URI{host: ^host, userinfo: nil} = next} <-
           uri |> URI.merge(location) |> URI.to_string() |> own_url(),
         # Not what failed to match: that may be a good address of another host.
         do: {:ok, next},
         else: (_ -> :error)
  end

  defp address(uri) do
    case Instance.current().config.test_simplefin_url do
      nil ->
        {uri, []}

      url ->
        test = URI.parse(url)

        {%{uri | scheme: test.scheme, host: test.host, port: test.port, authority: nil},
         [{"host", uri.host}]}
    end
  end

  defp unavailable(doing, answer) do
    Logger.warning("no proper answer from SimpleFIN (#{doing}): #{reason(answer)}")
    {:error, :unavailable}
  end

  # An answer, an address or a key must never reach the log.
  defp reason({:ok, status, _}), do: status
  defp reason({:error, %{reason: reason}}) when is_atom(reason), do: reason
  defp reason({:error, reason}) when is_atom(reason), do: reason
  defp reason({:error, %name{}}), do: inspect(name)
  defp reason(_), do: "unexpected"

  # Answers

  defp read(answer) do
    institutions =
      for %{"conn_id" => id, "name" => name} <- list(answer["connections"]),
          name = text(name, 200),
          into: %{},
          do: {id, name}

    {accounts, unreadable} =
      answer["accounts"]
      |> Enum.map(&read_account(&1, institutions))
      |> Enum.split_with(&match?(%{balance: _}, &1))

    errors =
      for %{"msg" => _} = error <- list(answer["errlist"]), do: read_error(error, institutions)

    {misuse, errors} = Enum.split_with(errors, &(&1.code == "gen.api"))
    # These are for whoever wrote the client.
    for %{message: message} <- misuse, do: Logger.warning("SimpleFIN objects: #{message}")

    %{accounts: Enum.uniq_by(accounts, & &1.id), errors: errors ++ unreadable}
  end

  defp read_account(%{} = account, institutions) do
    with {:ok, id} <- id(account["id"]),
         {:ok, balance} <- amount(account["balance"]),
         currency when currency != nil <- text(account["currency"], 200) do
      transactions =
        for transaction <- list(account["transactions"]),
            transaction = read_transaction(transaction),
            do: transaction

      %{
        id: id,
        name: text(account["name"], 100) || gettext("Unnamed Account"),
        institution: institutions[account["conn_id"]],
        connection_id: string(account["conn_id"]),
        currency: currency,
        balance: balance,
        balance_at: time(account["balance-date"]),
        holdings: read_holdings(account["holdings"], currency),
        transactions: Enum.uniq_by(transactions, & &1.id)
      }
    else
      _ -> unreadable(text(account["name"], 100), account)
    end
  end

  defp read_account(_, _), do: unreadable(nil, %{})

  # nil if it says nothing about them. Not every bank sends each one's value.
  defp read_holdings(holdings, currency) when is_list(holdings) do
    for(%{} = holding <- holdings, do: holding)
    # Two lots without an id are still two.
    |> Enum.uniq_by(&(string(&1["id"]) || make_ref()))
    |> Enum.flat_map(fn holding ->
      symbol = text(holding["symbol"], 50)

      if name = text(holding["description"], 200) || symbol do
        [
          %{
            symbol: symbol && String.upcase(symbol),
            name: name,
            currency: text(holding["currency"], 200) || currency,
            shares: known(amount(holding["shares"])),
            value: known(amount(holding["market_value"]))
          }
        ]
      else
        Logger.warning("SimpleFIN sent a holding that can't be read")
        []
      end
    end)
  end

  defp read_holdings(_, _), do: nil

  defp known({:ok, amount}), do: amount
  defp known(:error), do: nil

  defp unreadable(name, account) do
    %{
      code: "own.unreadable",
      message:
        gettext("SimpleFIN sent something about %{account} that Spending can't read.",
          account: name || gettext("an Account")
        ),
      institution: nil,
      connection_id: string(account["conn_id"]),
      account_id: string(account["id"])
    }
  end

  defp read_transaction(%{} = transaction) do
    with {:ok, id} <- id(transaction["id"]),
         {:ok, amount} <- amount(transaction["amount"]) do
      posted_at = time(transaction["posted"])

      %{
        id: id,
        amount: amount,
        description:
          text(transaction["description"], 500) || text(transaction["payee"], 500) ||
            gettext("No description"),
        payee: text(transaction["payee"], 500),
        pending: transaction["pending"] == true or posted_at == nil,
        posted_at: posted_at,
        transacted_at: time(transaction["transacted_at"])
      }
    else
      _ ->
        Logger.warning("SimpleFIN sent a Transaction that can't be read")
        nil
    end
  end

  defp read_transaction(_), do: nil

  defp read_error(error, institutions) do
    %{
      code: text(error["code"], 50) || "gen.",
      message: text(error["msg"], 500) || gettext("SimpleFIN reports a problem."),
      institution: institutions[error["conn_id"]],
      connection_id: string(error["conn_id"]),
      account_id: string(error["account_id"])
    }
  end

  defp list(list) when is_list(list), do: list
  defp list(_), do: []

  defp string(value), do: with({:ok, id} <- id(value), do: id, else: (_ -> nil))

  # PostgreSQL can't keep a zero byte.
  defp id(id) when is_binary(id) and byte_size(id) in 1..1000,
    do: if(String.contains?(id, <<0>>), do: :error, else: {:ok, id})

  defp id(_), do: :error

  defp amount(amount) when is_integer(amount), do: amount |> Integer.to_string() |> amount()

  defp amount(amount) when is_binary(amount) do
    if amount =~ ~r/\A[+-]?(\d{1,18}(\.\d{0,18})?|\.\d{1,18})\z/,
      do: Decimal.cast(amount),
      else: :error
  end

  defp amount(_), do: :error

  # 0 is how the protocol says "not yet".
  defp time(seconds) when is_integer(seconds) and seconds > 0 do
    case DateTime.from_unix(seconds * 1_000_000, :microsecond) do
      {:ok, time} -> time
      _ -> nil
    end
  end

  defp time(_), do: nil

  # Without what could hide or turn around other text, or nil if nothing is left.
  defp text(text, most) when is_binary(text) do
    text =
      text
      |> String.replace(~r/[\p{Cc}\p{Z}]+/u, " ")
      |> String.replace(~r/\p{Cf}/u, "")
      |> String.trim()
      |> String.slice(0, most)

    if text != "", do: text
  end

  defp text(_, _), do: nil
end
