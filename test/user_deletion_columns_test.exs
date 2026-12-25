defmodule Spending.UserDeletionColumnsTest do
  @moduledoc "That what stays of a Shared Account has nothing that others never saw. `SpendingWeb.FullLifeCase` says what to do when this fails."
  use SpendingWeb.FullLifeCase, async: true

  # What may stay: what those it is shared with saw all along, and what makes that what it
  # is. Any other table or column fails the test.
  @seen %{
    "accounts" =>
      ~w(id name currency institution starting_balance reported_balance balance_at synced_at gaps
         guessed_kind chosen_owed_as sign_evidence inserted_at),
    "transactions" =>
      ~w(id account_id date amount description pending inserted_at tags_by_rule guessed_category_id
         guessed_refund_of_id guessed_transfer_to_id),
    "transaction_edits" => ~w(transaction_id category_id note tags splits_chosen),
    "splits" => ~w(id transaction_id position category_id amount),
    "splits_by_rule" => ~w(id transaction_id position category_id amount),
    "shares" => ~w(account_id user_id counted inserted_at),
    # The household's
    "categories" => ~w(id key name color icon parent_id)
  }

  # With one of these, the whole Transaction goes.
  @gone_with ~w(hidden dropped_at)

  setup :share_fully

  test "every column that others never saw is empty", ctx do
    columns = columns(ctx)

    for {table, seen} <- @seen,
        %{"name" => name, "type" => type, "linked" => false} <- columns[table],
        name not in seen and name not in @gone_with do
      # Whatever it is for, it has something now.
      sql = ~s(UPDATE "#{table}" SET "#{name}" = #{something(type)})
      TestDatabase.query!(ctx.app.database, sql)
    end

    erase(ctx)
    left = left(ctx)
    assert length(left["accounts"]) == 3
    others = for {_, rows} <- ctx.before, row <- rows, do: key(row)

    for {table, rows} <- left, row <- rows, key(row) not in others, {name, value} <- row do
      assert name in Map.get(@seen, table, []) or value in [nil, false, "", []],
             "#{table}.#{name} still has #{inspect(value)}, which others couldn't see"
    end
  end

  defp key(row), do: row["id"] || row["transaction_id"] || row["account_id"]

  defp something("boolean"), do: "true"
  defp something("uuid"), do: "gen_random_uuid()"
  defp something("uuid[]"), do: "ARRAY[gen_random_uuid()]"
  defp something("text"), do: "gen_random_uuid()::text"
  defp something("text[]"), do: "'{zqx}'"
  defp something("jsonb"), do: ~s('["zqx"]')
  defp something("bytea"), do: "'zqx'"
  defp something("date"), do: "'2026-01-02'"
  defp something("timestamp" <> _), do: "'2026-01-02'"
  defp something(number) when number in ~w(integer bigint numeric), do: "7"
  defp something(type), do: flunk("say in something/1 what a #{type} can have")
end
