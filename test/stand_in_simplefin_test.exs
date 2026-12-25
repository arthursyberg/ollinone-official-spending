defmodule Spending.StandInSimpleFINTest do
  @moduledoc "Checks the stand-in against SimpleFIN's protocol and limits, not Spending."
  use SpendingWeb.AppCase, async: true

  setup do
    simplefin = start_simplefin()
    bank = StandInSimpleFIN.add_bank(simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(simplefin, bank, balance: "100")
    %{simplefin: simplefin, bank: bank, account: account}
  end

  defp claim(simplefin, token) do
    path = URI.parse(Base.decode64!(token)).path
    Req.post!(simplefin.url <> path, retry: false)
  end

  defp key(simplefin, opts \\ []) do
    uri = URI.parse(claim(simplefin, StandInSimpleFIN.setup_token(simplefin, opts)).body)
    assert uri.host == "bridge.simplefin.org"
    uri.userinfo
  end

  defp ask(simplefin, key, params \\ []) do
    Req.get!(simplefin.url <> "/simplefin/accounts",
      auth: {:basic, key},
      params: [version: 2] ++ params,
      retry: false
    )
  end

  defp days_ago(simplefin, days),
    do: simplefin.clock |> TestClock.now() |> DateTime.add(-days, :day) |> DateTime.to_unix()

  test "a setup token is claimed once", %{simplefin: simplefin} do
    token = StandInSimpleFIN.setup_token(simplefin)
    assert claim(simplefin, token).status == 200
    assert claim(simplefin, token).status == 403
    assert [_] = StandInSimpleFIN.misuse(simplefin)
  end

  test "accounts need a key, and show only its own banks", %{simplefin: simplefin, bank: bank} do
    other = StandInSimpleFIN.add_bank(simplefin, "City Bank")
    StandInSimpleFIN.add_account(simplefin, other)

    assert ask(simplefin, "nobody:nothing").status == 403
    assert %{"accounts" => [_, _]} = ask(simplefin, key(simplefin)).body

    assert %{"accounts" => [%{"conn_id" => ^bank}], "connections" => [_]} =
             ask(simplefin, key(simplefin, banks: [bank])).body
  end

  test "a request covers 45 days, from its start up to its end", ctx do
    %{simplefin: simplefin, account: account} = ctx
    first = days_ago(simplefin, 45)
    now = days_ago(simplefin, 0)
    StandInSimpleFIN.add_transaction(simplefin, account, id: "first", posted: first)
    StandInSimpleFIN.add_transaction(simplefin, account, id: "last", posted: now)
    StandInSimpleFIN.add_transaction(simplefin, account, id: "waiting", pending: true)
    key = key(simplefin)

    ids = fn params ->
      %{"accounts" => [%{"transactions" => transactions}]} = ask(simplefin, key, params).body
      Enum.map(transactions, & &1["id"])
    end

    assert ids.("start-date": first, "end-date": now) == ["first"]
    assert ids.("start-date": now, "end-date": now + 1, pending: 1) == ["waiting", "last"]
    assert StandInSimpleFIN.misuse(simplefin) == []

    body = ask(simplefin, key, "start-date": first - 1, "end-date": now).body
    assert %{"errlist" => [%{"code" => "gen.api"}], "accounts" => [account]} = body
    refute account["transactions"]
    assert [_] = StandInSimpleFIN.misuse(simplefin)
  end

  test "the daily quota warns, then disables the key", %{simplefin: simplefin} do
    key = key(simplefin)
    TestClock.advance(simplefin.clock, day: 1)
    for _ <- 1..24, do: assert(ask(simplefin, key).body["errlist"] == [])
    assert StandInSimpleFIN.misuse(simplefin) == []
    for _ <- 25..36, do: assert([%{"code" => "gen.api"}] = ask(simplefin, key).body["errlist"])
    assert ask(simplefin, key).status == 403
    TestClock.advance(simplefin.clock, day: 2)
    assert ask(simplefin, key).status == 403
  end

  test "the quota comes back a day later", %{simplefin: simplefin} do
    key = key(simplefin)
    TestClock.advance(simplefin.clock, day: 1)
    for _ <- 1..24, do: ask(simplefin, key)
    TestClock.advance(simplefin.clock, day: 1)
    assert ask(simplefin, key).body["errlist"] == []
  end

  test "a purchase settles, and the balance follows", ctx do
    %{simplefin: simplefin, account: account} = ctx
    id = StandInSimpleFIN.add_transaction(simplefin, account, amount: "-10.00", pending: true)
    balance = fn -> to_string(StandInSimpleFIN.balance(simplefin, account)) end
    assert balance.() == "100"

    settled = [id: "settled", amount: "-12.00", pending: false, posted: days_ago(simplefin, 0)]
    StandInSimpleFIN.change_transaction(simplefin, account, id, settled)
    assert balance.() == "88.00"

    StandInSimpleFIN.remove_transaction(simplefin, account, "settled")
    assert balance.() == "100"
  end

  test "one bank breaks while the others work", %{simplefin: simplefin, bank: bank} do
    other = StandInSimpleFIN.add_bank(simplefin, "City Bank")
    StandInSimpleFIN.add_account(simplefin, other)
    StandInSimpleFIN.break_bank(simplefin, bank, "Sign in again")

    assert %{"errlist" => [error], "accounts" => [_, _]} = ask(simplefin, key(simplefin)).body
    assert error == %{"code" => "con.auth", "conn_id" => bank, "msg" => "Sign in again"}
  end
end
