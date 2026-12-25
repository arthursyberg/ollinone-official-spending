defmodule Spending.UserDeletionAllTest do
  @moduledoc "That nothing at all is left of a User who shared no Account. `SpendingWeb.FullLifeCase` says what to do when this fails."
  use SpendingWeb.FullLifeCase, async: true

  # Nothing of a User's is ever in these. `unused_files` has only what couldn't be deleted
  # yet, and what is left in it is looked at all the same.
  @nobodys ~w(schema_migrations oban_peers unused_files)

  test "nothing is left of what they had anywhere", ctx do
    live_fully(ctx)

    for {table, rows} <- rows_by_table(ctx), table not in @nobodys do
      assert rows -- ctx.before[table] != [],
             "Dora has nothing in #{table}: let her, in live_fully/1, so that it is known to go"
    end

    erase(ctx)
    {categories, left} = Map.pop(left(ctx), "categories")
    # It is the household's, and says nothing of her.
    assert [%{"name" => "Climbing", "user_id" => nil}] = categories
    assert left == %{}

    now = rows_by_table(ctx)

    for {table, rows} <- ctx.before, table != "oban_jobs" do
      assert rows -- now[table] == [], "#{table} lost what isn't hers"
    end

    assert files(ctx.app) == [png("ben")]
  end
end
