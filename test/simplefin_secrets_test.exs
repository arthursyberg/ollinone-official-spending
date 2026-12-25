defmodule Spending.SimpleFINSecretsTest do
  @moduledoc """
  Setup tokens and access keys stay secret: encrypted in the database, and in no
  log or page. Not `async`, as it turns on the whole VM's log.
  """
  use SpendingWeb.AppCase, async: false
  import ExUnit.CaptureLog

  setup do
    level = Logger.level()
    Logger.configure(level: :debug)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  test "neither the log, the pages nor the database show them" do
    app = start_spending()
    simplefin = app.simplefin
    bank = StandInSimpleFIN.add_bank(simplefin, "Village Bank")
    StandInSimpleFIN.add_account(simplefin, bank)
    conn = sign_in(app, "ana")
    test = self()

    log =
      capture_log(fn ->
        # Every way it can go wrong first.
        {:ok, view, _} = live(conn, "/connections")
        token = StandInSimpleFIN.setup_token(simplefin)

        for answer <- [:no_answer, {500, "oops"}, {:redirect, "https://elsewhere.test/"}] do
          StandInSimpleFIN.answer_next(simplefin, :claim, answer)
          view |> form("#connect", connection: %{token: token}) |> render_submit()
          until(fn -> has_element?(view, "button:not([disabled])", "Connect") end)
        end

        page = connect_simplefin(conn, token)
        StandInSimpleFIN.answer_next(simplefin, :accounts, {500, "oops"})
        {:ok, other, _} = live(conn, "/connections")
        second = StandInSimpleFIN.setup_token(simplefin)
        other |> form("#connect", connection: %{token: second}) |> render_submit()
        until(fn -> render(other) =~ "will try again by itself" end)

        send(test, {:shown, [token, second], render(page) <> render(other)})
      end)

    assert_received {:shown, tokens, pages}
    # So that it says something: the log is on.
    assert log =~ "SELECT"
    assert log =~ "no proper answer from SimpleFIN"

    secrets = tokens ++ StandInSimpleFIN.secrets(simplefin)
    assert length(secrets) == 8
    kept = everything(app.database)
    assert kept =~ "Village Bank"

    for secret <- secrets do
      refute log =~ secret
      refute pages =~ secret
      refute kept =~ secret
      # As the database writes bytes
      refute kept =~ Base.encode16(secret, case: :lower)
    end
  end

  defp everything(database) do
    tables =
      TestDatabase.query!(
        database,
        "SELECT table_name FROM information_schema.tables WHERE table_schema = 'public'"
      )

    for [table] <- tables,
        [row] <- TestDatabase.query!(database, ~s(SELECT t::text FROM "#{table}" t)),
        into: "",
        do: row <> "\n"
  end
end
