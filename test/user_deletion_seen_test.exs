defmodule Spending.UserDeletionSeenTest do
  @moduledoc "That those a Deleted User shared with see the same as before, and nothing else is there. `SpendingWeb.FullLifeCase` says what to do when this fails."
  use SpendingWeb.FullLifeCase, async: true

  setup :share_fully

  # All that Ben sees of the Accounts, but whose they are
  defp seen(ctx) do
    accounts =
      for path <- ctx.paths do
        view = open(ctx.ben, path)
        {text(query(view, "#balance")), text(query(view, "[data-total]"))}
      end

    worth = ctx.ben |> once("/net-worth") |> query(".net-worth") |> text()
    report = for cell <- ctx.ben |> once("/reports") |> query("main table td"), do: text(cell)
    {accounts, worth, report, rows(ctx.ben)}
  end

  test "nothing changes for others, and what they couldn't see is gone", ctx do
    before = seen(ctx)
    # What is Hidden, $90.00 of this, always was in the balance.
    assert {[{"$428.00", _}, _], "" <> worth, [_ | _], _} = before
    assert worth =~ "$"
    refute inspect(before) =~ ~r/zqx/i
    with_her = rows_by_table(ctx)
    sub = StandInHub.sub(ctx.app.hub, "dora")

    erase(ctx)
    assert seen(ctx) == before

    # What she typed and her bank said is nowhere,
    now = rows_by_table(ctx)
    everything = inspect(now, limit: :infinity, printable_limit: :infinity)
    refute everything =~ ~r/zqx/i
    refute everything =~ inspect(sub)

    # nor is the id of anything that went,
    ids = &for {_, rows} <- &1, row <- rows, "" <> id <- [row["id"]], do: id
    gone = ids.(with_her) -- ids.(now)
    assert length(gone) > 10

    for {table, rows} <- now, said = inspect(rows, limit: :infinity), id <- gone do
      refute said =~ id, "#{table} still has the id #{id}"
    end

    # nor any file.
    assert files(ctx.app) == [png("ben")]
  end
end
