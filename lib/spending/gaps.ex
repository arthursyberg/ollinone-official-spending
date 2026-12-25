defmodule Spending.Gaps do
  @moduledoc """
  Stretches of time that SimpleFIN couldn't fill any more, kept in an Account's `gaps`:
  when to say that there is one, and when it turns out to be there after all.

  `complete_until` is up to when an Account is complete, and `first` is when the first
  settled Transaction was posted that came since then, or nil if none did.
  """
  import Ecto.Query
  alias Spending.{Account, Repo, Transaction}

  # Banks may add to days that were already asked for.
  @overlap_days 5
  # Most banks keep this much for SimpleFIN.
  @kept_days 90

  @doc "How many days before `complete_until` are asked for again."
  def overlap_days, do: @overlap_days

  @doc "Whether what came begins only after the time up to which the Account is complete."
  def late?(%{complete_until: since}, first),
    do: since != nil and (first == nil or DateTime.after?(first, since))

  @doc "Whether what came begins later than what is known to be in the days before."
  def lacking?(%{complete_until: since} = account, first) do
    late?(account, first) and
      Repo.exists?(
        from t in Transaction,
          where: t.account_id == ^account.id and not t.pending and is_nil(t.dropped_at),
          where:
            t.posted_at >= ^DateTime.add(since, -@overlap_days, :day) and t.posted_at < ^since
      )
  end

  @doc "Whether an answer that is lacking was only a part, as no bank forgets that soon."
  def partial?(account, first, asked_at) do
    lacking?(account, first) and
      (first == nil or DateTime.diff(asked_at, account.complete_until, :day) < @overlap_days)
  end

  @doc "Whether banks may have forgotten something of that time when they were asked."
  def forgotten?(since, asked_at), do: DateTime.diff(asked_at, since) > @kept_days * 86_400

  @doc """
  The gaps of an Account that another SimpleFIN Connection feeds from now on, which
  asked for all there is at `asked_at`.
  """
  def after_reconnecting(account, first, asked_at, now) do
    if late?(account, first) and
         (lacking?(account, first) or forgotten?(account.complete_until, asked_at)),
       do: add(account.gaps, account.complete_until, first || now),
       else: account.gaps
  end

  def add(gaps, from, to), do: gaps ++ [%Account.Gap{from: from, to: to}]

  @doc "What is left of the gaps once something came that was posted then."
  def narrow(gaps, nil), do: gaps

  def narrow(gaps, first) do
    for gap <- gaps,
        DateTime.after?(first, gap.from),
        do: if(DateTime.before?(first, gap.to), do: %{gap | to: first}, else: gap)
  end
end
