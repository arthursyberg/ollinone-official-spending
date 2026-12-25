defmodule Spending.Matching do
  @moduledoc """
  Decides what a bank's answer about one Account means for what is stored. It is
  a pure function: `Spending.Sync` loads what it needs and carries out the plan.

  An id is always the same Transaction, and two ids in one answer are always two
  Transactions. So only one that is *gone*, not in the answer though it should
  be, can have become one that *came*, under an id that wasn't there before. That is
  how most banks settle a Pending one. Whether they fit goes by merchant, day and
  amount, with room for a tip.

  It is sure when a gone one and a came one fit only each other, or when as many
  came as are gone, each with the same amount: then the total is right whichever
  is which. The stored one takes over what the bank says now and keeps everything
  else. Whenever it isn't sure, all stay and are possible duplicates.

  An answer with errors, or without a settled Transaction that must be in it, is
  only a part: it can add and update, but whatever is gone from it stays, and what
  fits is a possible duplicate until a complete answer comes.

  A Pending one that is gone and became nothing was dropped. It is only marked so,
  because some banks take it away days before they send the settled one, which
  then still finds it.

  Some holds are for a very different amount than what they settle at, as at a hotel or for
  fuel. If the User worked on a Pending one that is gone, and only the amount of what came
  there doesn't fit, the two are possible duplicates, never taken for one. When they say
  that it is another one, the Pending one was dropped after all.

  Whatever may be a Hidden one is hidden, also where nothing is asked: that asks for
  less than the above, as banks may give a purchase another name when it settles.
  """

  # Days between a purchase and the day its settled one has. Days in two time
  # zones, and first seen by a sync, may differ a little the other way.
  @early 2
  @late 10
  @most_with_tip Decimal.new("1.5")

  @typedoc "One in the answer, as it would be stored. Its `id` is used only if it is new."
  @type row :: %{
          :id => String.t(),
          :source_id => String.t(),
          :pending => boolean,
          :date => Date.t(),
          :amount => Decimal.t(),
          :merchant => String.t(),
          :posted_at => DateTime.t() | nil,
          :transacted_at => DateTime.t() | nil,
          optional(atom) => term
        }

  @typedoc """
  What the answer can say:

    * `complete`: it has no errors about this Account
    * `latest`: it has everything since the last complete one, up to now
    * `expected`: from when to when it must have every settled one that is known,
      or nil
    * `worked_on`: not of the answer, but the ids of those stored that have work of the
      User, from `Spending.Duplicates.worked_on/1`
  """
  @type answer :: %{
          complete: boolean,
          latest: boolean,
          expected: {DateTime.t(), DateTime.t()} | nil,
          worked_on: MapSet.t()
        }

  @typedoc """
  What to do, by the ids of what is stored:

    * `save`: rows to add, or to update by their `source_id`
    * `replace`: a stored one, and the new row that takes its place
    * `merge`: a stored one, and another stored one that takes its place
    * `ask`: possible duplicates, a gone one with a came one, neither of which is dropped then
    * `present`: those asked about that aren't gone after all, so that nothing is asked
    * `drop`: Pending ones that the bank dropped
    * `hide`: those that may be a Hidden one
  """
  @type plan :: %{
          save: [row],
          replace: [{String.t(), row}],
          merge: [{String.t(), String.t()}],
          ask: [{String.t(), String.t()}],
          present: [String.t()],
          drop: [String.t()],
          hide: [String.t()]
        }

  @doc """
  `stored` are the Account's `Spending.Transaction`s: at least those that are in
  the answer by `source_id`, Pending, `expected` to be in it, or in one of `pairs`, the
  `Spending.PossibleDuplicate`s of which neither is dropped. Whether one is Hidden is in its
  `edit`, if that is loaded.
  """
  @spec plan([Spending.Transaction.t()], [Spending.PossibleDuplicate.t()], [row], answer) :: plan
  def plan(stored, pairs, arrived, answer) do
    known = Map.new(stored, &{&1.source_id, &1})
    by_id = Map.new(stored, &{&1.id, &1})
    here = MapSet.new(arrived, & &1.source_id)
    {present, absent} = Enum.split_with(stored, &(&1.source_id in here))
    new = Enum.reject(arrived, &is_map_key(known, &1.source_id))

    {answered, open} = Enum.split_with(pairs, & &1.answered)
    kept = for %{gone_id: g, came_id: c} <- answered, fits?(by_id[g], by_id[c]), do: g
    present_ids = MapSet.new(present, & &1.id)
    {over, open} = Enum.split_with(open, &(&1.gone_id in present_ids))
    asked = MapSet.new(open, & &1.gone_id)
    came = MapSet.new(open, & &1.came_id)

    gone =
      for t <- absent,
          t.dropped_at == nil and t.id not in came,
          t.pending or t.id in asked or expected?(t, answer.expected),
          do: t

    # Those asked about because of their amount stay so, unless one that fits comes.
    {open, other_amount} =
      open
      |> Enum.map(&{by_id[&1.gone_id], by_id[&1.came_id]})
      |> Enum.split_with(fn {g, c} -> fits?(g, c) end)

    edges =
      open ++
        for g <- gone, c <- new, not c.pending, fits?(g, c), do: {g, c}

    with_match = MapSet.new(edges ++ other_amount, fn {g, _} -> g.id end)
    alone = Enum.reject(gone, &(&1.id in with_match or &1.id in kept))
    {pending, missing} = Enum.split_with(alone, & &1.pending)
    complete = answer.complete and missing == []
    {matches, unsure} = if complete, do: decide(edges), else: {[], edges}

    # What nothing settled fits may be dropped, or have become another Pending one.
    dropped = if complete and answer.latest, do: pending, else: []
    left = without(new, edges)
    again = certain(dropped, left)
    left = without(left, again)
    earlier = Enum.filter(absent, &((&1.pending and &1.dropped_at) && !&1.duplicate_of_id))
    late = certain(earlier, left)
    left = without(left, late)

    other_amount =
      for g <- dropped ++ if(answer.complete, do: earlier, else: []),
          g.id in answer.worked_on,
          not Enum.any?(again ++ late, fn {matched, _} -> matched.id == g.id end),
          c <- left,
          not c.pending,
          same_but_amount?(g, c),
          do: {g, c}

    asked_now = MapSet.new(other_amount, fn {g, _} -> g.id end)

    new_ids = MapSet.new(new, & &1.id)
    matches = matches ++ again ++ late
    {replace, merge} = Enum.split_with(matches, fn {_, c} -> c.id in new_ids end)
    replaced = MapSet.new(replace, fn {_, c} -> c.id end)
    became = MapSet.new(again, fn {g, _} -> g.id end)

    %{
      save:
        Enum.reject(arrived, &(&1.id in replaced or settled_by_user?(known[&1.source_id], &1))),
      replace: for({g, c} <- replace, do: {g.id, c}),
      merge: for({g, c} <- merge, do: {g.id, c.id}),
      ask: for({g, c} <- unsure ++ other_amount, do: {g.id, c.id}),
      present: over |> Enum.map(& &1.gone_id) |> Enum.uniq(),
      drop: for(t <- dropped, t.id not in became and t.id not in asked_now, do: t.id),
      hide: hide(absent, new, matches)
    }
  end

  # By the ids they have after the plan is carried out. What is made one with a Hidden
  # one needs nothing here.
  defp hide(absent, new, matches) do
    stays = Map.new(matches, fn {g, c} -> {c.id, g.id} end)
    settled = MapSet.new(matches, fn {g, _} -> g.id end)

    for(
      g <- absent,
      g.duplicate_of_id == nil,
      c <- new,
      hidden?(g) or hidden?(c),
      fits?(g, c) or (g.id not in settled and may_be?(g, c)),
      id <- [g.id, Map.get(stays, c.id, c.id)],
      do: id
    )
    |> Enum.uniq()
  end

  defp hidden?(%{edit: %{hidden: hidden}}), do: hidden
  defp hidden?(_), do: false

  # Less than `fits?/2`: the same shop or the same amount will do.
  defp may_be?(%{pending: true} = gone, came) do
    Date.diff(came.date, gone.date) in -@early..@late//1 and
      Decimal.negative?(gone.amount) == Decimal.negative?(came.amount) and
      (Decimal.equal?(gone.amount, came.amount) or same_merchant?(gone, came))
  end

  defp may_be?(_gone, _came), do: false

  # A User's answer holds against a bank that brings the Pending one back.
  defp settled_by_user?(nil, _row), do: false
  defp settled_by_user?(stored, row), do: stored.duplicate_of_id != nil and row.pending

  defp expected?(_transaction, nil), do: false

  defp expected?(%{posted_at: posted_at}, {from, to}),
    do:
      posted_at != nil and not DateTime.before?(posted_at, from) and
        DateTime.before?(posted_at, to)

  defp without(rows, edges) do
    taken = MapSet.new(edges, fn {_, c} -> c.id end)
    Enum.reject(rows, &(&1.id in taken))
  end

  # Only what is sure
  defp certain(gone, came) do
    {matches, _} = decide(for g <- gone, c <- came, fits?(g, c), do: {g, c})
    matches
  end

  # Which pairs are sure, and which aren't
  defp decide(edges) do
    edges
    |> groups()
    |> Enum.reduce({[], []}, fn group, {matches, unsure} ->
      case match(group) do
        nil -> {matches, group ++ unsure}
        found -> {found ++ matches, unsure}
      end
    end)
  end

  # Pairs that have one in common, directly or through others, belong together.
  defp groups(edges) do
    Enum.reduce(edges, [], fn {g, c} = edge, groups ->
      {touching, apart} =
        Enum.split_with(groups, &Enum.any?(&1, fn {g2, c2} -> g2.id == g.id or c2.id == c.id end))

      [[edge | Enum.concat(touching)] | apart]
    end)
  end

  defp match([edge]), do: [edge]

  defp match(edges) do
    gone = edges |> Enum.map(&elem(&1, 0)) |> in_order()
    came = edges |> Enum.map(&elem(&1, 1)) |> in_order()
    pairs = Enum.zip(gone, came)
    ids = MapSet.new(edges, fn {g, c} -> {g.id, c.id} end)

    if length(gone) == length(came) and
         Enum.all?(pairs, fn {g, c} ->
           {g.id, c.id} in ids and Decimal.equal?(g.amount, c.amount)
         end),
       do: pairs
  end

  # By amount, and those with the same one by time
  defp in_order(transactions) do
    transactions
    |> Enum.uniq_by(& &1.id)
    |> Enum.sort_by(&{Date.to_gregorian_days(&1.date), time(&1), &1.source_id})
    |> Enum.sort_by(& &1.amount, Decimal)
  end

  defp time(%{transacted_at: transacted_at, posted_at: posted_at}),
    do: if(time = transacted_at || posted_at, do: DateTime.to_unix(time), else: 0)

  # Whether `came` may be what `gone` became
  defp fits?(%{pending: true} = gone, came),
    do: amount_fits?(gone.amount, came.amount) and same_but_amount?(gone, came)

  # A settled one doesn't change any more, only its id.
  defp fits?(gone, came) do
    not came.pending and gone.date == came.date and Decimal.equal?(gone.amount, came.amount) and
      same_merchant?(gone, came)
  end

  defp same_but_amount?(gone, came) do
    days = Date.diff(came.date, gone.date)
    late = if bought_on?(came), do: @early, else: @late

    days in -@early..late//1 and
      Decimal.negative?(gone.amount) == Decimal.negative?(came.amount) and
      same_merchant?(gone, came)
  end

  # Its day is that of the purchase, not when it settled. Some banks send that one twice.
  defp bought_on?(%{transacted_at: transacted_at, posted_at: posted_at}),
    do: transacted_at != nil and posted_at != nil and DateTime.diff(posted_at, transacted_at) > 0

  defp amount_fits?(gone, came) do
    Decimal.equal?(gone, came) or
      (Decimal.negative?(gone) and Decimal.lt?(came, gone) and
         not Decimal.lt?(came, Decimal.mult(gone, @most_with_tip)))
  end

  # Either may say more than the other, such as a place after the name.
  defp same_merchant?(a, b) do
    {a, b} = {words(a.merchant), words(b.merchant)}
    a != [] and b != [] and (List.starts_with?(a, b) or List.starts_with?(b, a))
  end

  defp words(name) do
    ~r/[^\p{L}\p{N}]+/u
    |> Regex.split(String.downcase(name || ""), trim: true)
    |> Enum.reject(&(&1 == "pending"))
  end
end
