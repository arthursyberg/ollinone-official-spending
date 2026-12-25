defmodule Spending.Recognizing do
  @moduledoc """
  Decides which new SimpleFIN Accounts are earlier ones that came under another
  id. It is a pure function: `Spending.SameAccounts` loads what it needs and does
  what follows.

  One is recognised by its bank, name and currency, and by its settled
  Transactions: of the days that both have, most must be in both. It is sure only
  if that holds for one earlier Account, and for no other new one. A new one that
  is only alike, or only has the same Transactions, may be that Account.
  """
  alias Spending.Account

  @type transaction :: %{date: Date.t(), amount: Decimal.t(), description: String.t()}
  @type seen :: {Account.t(), [transaction]}

  @doc "Pairs of ids, a new one with an earlier one: those that are the `same`, and those that `may_be`."
  @spec pairs([seen], [seen]) :: %{
          same: [{String.t(), String.t()}],
          may_be: [{String.t(), String.t()}]
        }
  def pairs(new, earlier) do
    found =
      for {n, _} = new <- new,
          {e, _} = earlier <- earlier,
          n.currency == e.currency,
          verdict = verdict(new, earlier),
          do: {verdict, n.id, e.id}

    likely = for {:same, n, e} <- found, do: {n, e}

    same =
      for {n, e} = pair <- likely,
          Enum.count(likely, &(elem(&1, 0) == n)) == 1,
          Enum.count(likely, &(elem(&1, 1) == e)) == 1,
          do: pair

    taken = Enum.flat_map(same, &Tuple.to_list/1)
    may_be = for {_, n, e} <- found, n not in taken and e not in taken, do: {n, e}
    %{same: same, may_be: may_be}
  end

  defp verdict({new, new_ones}, {earlier, earlier_ones}) do
    bank = plain(new.institution) == plain(earlier.institution)
    name = plain(new.name) == plain(earlier.name)
    shared = overlap?(new_ones, earlier_ones)

    cond do
      bank and name and shared -> :same
      (bank and name) or (shared and (bank or name)) -> :may_be
      true -> nil
    end
  end

  defp plain(text), do: text && text |> String.downcase() |> String.split() |> Enum.join(" ")

  defp overlap?([], _), do: false
  defp overlap?(_, []), do: false

  defp overlap?(a, b) do
    [{first_a, last_a}, {first_b, last_b}] = for list <- [a, b], do: span(list)
    first = Enum.max([first_a, first_b], Date)
    last = Enum.min([last_a, last_b], Date)

    [a, b] =
      for list <- [a, b] do
        for t <- list,
            Date.compare(t.date, first) != :lt,
            Date.compare(t.date, last) != :gt,
            do: {t.date, Decimal.normalize(t.amount), t.description}
      end

    # Two that are alike count twice.
    both = length(a) - length(a -- b)
    both * 2 > max(length(a), length(b))
  end

  defp span(transactions),
    do: transactions |> Enum.map(& &1.date) |> then(&{Enum.min(&1, Date), Enum.max(&1, Date)})
end
