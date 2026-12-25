defmodule Spending.AccountGuess do
  @moduledoc """
  Works out what a bank doesn't say about a SimpleFIN Account: its kind, and
  whether the balance is below or above zero when money is owed.

  A guess never touches what the User chose; `Spending.Account` puts the two
  together. `Spending.Sync` calls `before/2` and `learn/3` around saving what the
  bank sent, in the same database transaction.
  """
  import Ecto.Query
  alias Spending.{Account, Repo, Transaction}

  # What a name says, the likeliest first when it says several.
  @says [
    loan:
      ~r/\b(loans?|mortgages?|heloc|home equity|lines? of credit|financing|auto finance|lending)\b/,
    card: ~r/(?<!debit )\bcard\b|\b(visa|mastercard|master card|amex|american express)\b/,
    investment:
      ~r/\b(40[13]\s*\(?[kb]\b|457\s*\(?b\b|529 (plan|college)|ira(?!['’])|roth|brokerage|invest\w*|retirement|pension|annuity|stocks?|securities|mutual funds?|etfs?|portfolio|crypto\w*|bitcoin)\b/u,
    savings: ~r/\b(savings?|money market|certificates?|cds?)\b/,
    checking: ~r/\b(checking|chequing|current account|debit card)\b/
  ]
  @hints [
    card: ~r/\b(credit|platinum|sapphire|freedom|rewards|cash ?back|discover)\b/,
    investment:
      ~r/\b(fidelity|vanguard|schwab|robinhood|e\*?trade|betterment|wealthfront|coinbase)\b/
  ]

  @most_evidence 3

  @doc "The kind, and whether the guess is `:sure` or `:unsure`."
  @spec kind(Spending.SimpleFIN.account()) :: {Account.kind(), :sure | :unsure}
  def kind(source) do
    name = String.downcase(source.name)
    bank = String.downcase(source.institution || "")

    case {said(name, @says), source.holdings not in [nil, []]} do
      {[:investment], _} -> {:investment, :sure}
      {[], true} -> {:investment, :sure}
      {_, true} -> {:investment, :unsure}
      {[kind], false} -> {kind, :sure}
      {[kind | _], false} -> {kind, :unsure}
      {[], false} -> {hint(name, bank, source.balance), :unsure}
    end
  end

  defp said(text, patterns), do: for({kind, pattern} <- patterns, text =~ pattern, do: kind)

  # A bank is often named after only one of the things it does.
  defp hint(name, bank, balance) do
    case said(name, @hints) ++ said(bank, @says) ++ said(bank, @hints) do
      [kind | _] -> kind
      [] -> if Decimal.negative?(balance), do: :card, else: :checking
    end
  end

  @doc "What is stored of the Account now, for `learn/3`."
  def before(connection, source) do
    account =
      Repo.get_by(Account, simplefin_connection_id: connection.id, source_id: source.id)

    if account, do: {account, sums(account.id)}
  end

  @doc "Stores what can be told now that the bank's answer is saved."
  def learn(account_id, before, source) do
    {account, old_sums} = before || {%Account{}, nil}
    sums = sums(account_id)
    evidence = account.sign_evidence

    moved =
      if old_sums do
        change = Decimal.sub(source.balance, account.reported_balance)
        direction(change, Enum.zip_with(sums, old_sums, &Decimal.sub/2))
      else
        0
      end

    # If all of its history is in, it began at zero and all of the balance is movement.
    moved = if moved == 0 and evidence == 0, do: direction(source.balance, sums), else: moved
    evidence = (evidence + moved) |> max(-@most_evidence) |> min(@most_evidence)

    from(a in Account, where: a.id == ^account_id)
    |> Repo.update_all(set: [sign_evidence: evidence] ++ new_kind(account, source))
  end

  # An unsure guess stays as it was, so that an Account doesn't go back and forth
  # with its balance.
  defp new_kind(account, source) do
    case kind(source) do
      {kind, :sure} -> [guessed_kind: kind, kind_unsure: false]
      {kind, :unsure} when account.guessed_kind == nil -> [guessed_kind: kind, kind_unsure: true]
      _ -> []
    end
  end

  # 1 if the balance goes down with a Debit, -1 if it goes up, 0 if that can't be
  # told. Banks differ on whether Pending Transactions are in it.
  defp direction(change, sums) do
    Enum.find_value(sums, 0, fn sum ->
      cond do
        Decimal.equal?(change, 0) -> nil
        Decimal.equal?(change, sum) -> 1
        Decimal.equal?(change, Decimal.negate(sum)) -> -1
        true -> nil
      end
    end)
  end

  # What the settled Transactions come to, and all of them.
  defp sums(account_id) do
    from(t in Transaction,
      where: t.account_id == ^account_id and is_nil(t.dropped_at),
      select: [
        coalesce(filter(sum(t.amount), not t.pending), 0),
        coalesce(sum(t.amount), 0)
      ]
    )
    |> Repo.one!()
  end
end
