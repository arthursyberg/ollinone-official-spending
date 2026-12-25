defmodule SpendingWeb.MeanwhileCase do
  @moduledoc """
  What a page reads takes several queries, and a sync, a deletion or another window may
  change anything between any two of them. `assert_holds_up/4` tries every such moment.
  """
  use ExUnit.CaseTemplate
  import ExUnit.Assertions
  import Phoenix.ConnTest
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  alias Spending.{Instance, TestDatabase}

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.AppCase, async: true
      import SpendingWeb.MeanwhileCase
      setup :start
    end
  end

  @doc "Ana's Account `ctx.checking` has a bill, and she has another one, so a page has all its parts."
  def start(_) do
    app = start_spending()
    Spending.TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    conn = sign_in(app, "ana")
    sign_in(app, "ben")
    add_account(conn, name: "Savings")
    checking = add_account(conn, name: "Checking", starting_balance: "5000")

    for month <- 3..6 do
      fields = [description: "Rent", amount: "900", date: "2026-0#{month}-01", category: "Gifts"]
      add_transaction(conn, checking, fields)
    end

    %{app: app, conn: conn, checking: checking}
  end

  @doc "Runs those SQL statements, all or none."
  def change(ctx, statements),
    do: TestDatabase.query!(ctx.app.database, "DO $$ BEGIN #{statements} END $$")

  @doc """
  Opens the page once for each query it makes, and runs the SQL `change` right after that
  query. `undo` is the SQL that brings back what was there. The page may say that it isn't
  found, or load again, but not break.
  """
  def assert_holds_up(ctx, path, change, undo) do
    test = self()
    repo = ctx.app.instance.repo
    asked = :atomics.new(2, [])
    handler = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler,
      [:spending, :repo, :query],
      fn _, _, %{query: query}, _ ->
        # Not those of jobs and clocks, which may come when the page is done.
        if Instance.current().repo == repo and for?(test) do
          # In one step, as a page makes some of its queries at the same time.
          if :atomics.add_get(asked, 1, 1) == :atomics.get(asked, 2) do
            send(test, {:changed_after, query, tried(fn -> change(ctx, change) end)})
          end
        end
      end,
      nil
    )

    try do
      count = try_from(ctx, path, undo, asked, 1)
      assert count > 5, "#{path} made only #{count} queries"
    after
      :telemetry.detach(handler)
    end
  end

  defp try_from(ctx, path, undo, asked, at) do
    :atomics.put(asked, 1, 0)
    :atomics.put(asked, 2, at)
    broke = open(ctx.conn, path)
    :atomics.put(asked, 2, 0)

    receive do
      {:changed_after, query, failed} ->
        if failed, do: flunk(failed)
        assert broke == nil, "#{path} broke by a change after #{query}\n#{broke}"
        change(ctx, undo)
        try_from(ctx, path, undo, asked, at + 1)
    after
      0 -> at
    end
  end

  # Whether this process is the test, or works for it as the page does
  defp for?(test), do: test in [self() | Process.get(:"$callers", [])]

  # What went wrong, or nil. Telemetry would keep quiet about it.
  defp tried(change) do
    change.()
    nil
  rescue
    error -> Exception.message(error)
  end

  # What went wrong, or nil
  defp open(conn, path) do
    Process.flag(:trap_exit, true)

    case live(conn, path) do
      {:ok, view, _} ->
        render(view)
        GenServer.stop(view.pid)
        nil

      {:error, {redirect, _}} when redirect in [:redirect, :live_redirect] ->
        nil
    end
  rescue
    Spending.Access.NotFound -> nil
    error -> Exception.format(:error, error, __STACKTRACE__)
  catch
    :exit, reason ->
      if inspect(reason) =~ "status: 404", do: nil, else: Exception.format_exit(reason)
  end
end
