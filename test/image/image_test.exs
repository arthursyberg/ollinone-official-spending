defmodule Spending.ImageTest do
  @moduledoc """
  The built image under the Hub's sandbox (OllinOne `internal/lifecycle/docker.go`).
  Build it first; `SPENDING_IMAGE` names another image than `ollinone-spending:test`.
  """
  use ExUnit.Case, async: true

  @moduletag :image
  @moduletag timeout: 120_000

  @image System.get_env("SPENDING_IMAGE", "ollinone-spending:test")
  @receipts "/var/lib/spending/receipts"

  setup do
    id = "spending-image-test-" <> Base.encode16(:crypto.strong_rand_bytes(4), case: :lower)
    ctx = %{app: id, postgres: id <> "-pg", network: id, receipts: id <> "-receipts"}

    on_exit(fn ->
      System.cmd("docker", ["rm", "-f", "-v", ctx.app, ctx.postgres], stderr_to_stdout: true)
      System.cmd("docker", ["volume", "rm", ctx.receipts], stderr_to_stdout: true)
      System.cmd("docker", ["network", "rm", ctx.network], stderr_to_stdout: true)
    end)

    docker(~w(network create #{ctx.network}))
    start_app(ctx)
    {:ok, ctx}
  end

  # As the Hub starts it. The Hub and, at first, the database can't be reached.
  defp start_app(ctx) do
    env = [
      OLLINONE_APP_URL: "https://spending.hub.test",
      OLLINONE_POSTGRES_MAIN_URL:
        "postgres://spending:spending@postgres:5432/spending?sslmode=disable",
      OLLINONE_OIDC_CLIENT_ID: "fyi.ollinone.spending",
      OLLINONE_OIDC_CLIENT_SECRET: "test-client-secret",
      OLLINONE_OIDC_ISSUER: "https://hub.hub.test/oidc",
      OLLINONE_OIDC_DISCOVERY_URL:
        "http://hub.home.arpa:8082/oidc/.well-known/openid-configuration",
      OLLINONE_NOTICE_KEY: Base.encode64(:binary.copy(<<0>>, 32)),
      OLLINONE_SECRET_MAIN: String.duplicate("5", 64),
      DEFAULT_TIMEZONE: "UTC"
    ]

    # Erlang needs this under emulation, on an ARM machine. The Core has none.
    env =
      if docker(~w(info --format {{.Architecture}})) == "x86_64",
        do: env,
        else: [{:ERL_AFLAGS, "+JMsingle true"} | env]

    docker(
      ~w(run -d --name #{ctx.app} --network #{ctx.network} --platform linux/amd64 --read-only
         --tmpfs /tmp:rw,noexec,nosuid,nodev,size=64m --tmpfs /run:rw,noexec,nosuid,nodev,size=16m
         --cap-drop ALL --security-opt no-new-privileges --pids-limit 1024
         -v #{ctx.receipts}:#{@receipts} -p 127.0.0.1::8080) ++
        Enum.flat_map(env, fn {name, value} -> ["-e", "#{name}=#{value}"] end) ++ [@image]
    )
  end

  test "is built for linux/amd64 and runs as another user than root", ctx do
    assert docker(~w(image inspect --format {{.Os}}/{{.Architecture}} #{@image})) == "linux/amd64"
    assert docker(~w(exec #{ctx.app} id -u)) == "65534"
  end

  test "can write to its receipts storage, and nowhere else", ctx do
    docker(~w(exec #{ctx.app} sh -c) ++ ["echo receipt > #{@receipts}/a"])

    assert docker(~w(exec #{ctx.app} cat #{@receipts}/a)) == "receipt"
    assert {_, 1} = System.cmd("docker", ~w(exec #{ctx.app} touch /app/a), stderr_to_stdout: true)
  end

  test "is healthy before the database is there, then migrates it, and stops in time", ctx do
    until(fn -> status(ctx, "/healthz") == 200 end)
    refute docker(~w(logs #{ctx.app})) =~ "database migrated"

    start_postgres(ctx)

    until(fn -> docker(~w(logs #{ctx.app})) =~ "database migrated" end)

    # Sign-in needs the Hub, which isn't there. The page that says so has everything a page needs.
    page = get(ctx, "/")
    assert page.status == 503
    assert page.body =~ "Can&#39;t reach your Hub"

    [script] = Regex.run(~r"/assets/js/app-[^\"]+", page.body)
    [style] = Regex.run(~r"/assets/css/app-[^\"]+", page.body)
    [font] = Regex.run(~r"/fonts/archivo-latin-wght-normal-[^\"]+", page.body)
    assert get(ctx, style).body =~ font
    for path <- [script, font], do: assert(status(ctx, path) == 200)

    # A request never finished, which a naive stop would wait for.
    {:ok, socket} = :gen_tcp.connect(~c"127.0.0.1", port(ctx), [:binary, active: false])
    :ok = :gen_tcp.send(socket, "GET /healthz HTTP/1.1\r\nhost: x\r\n")

    {microseconds, _} = :timer.tc(fn -> docker(~w(stop --time 10 #{ctx.app})) end)
    assert microseconds < 10_000_000

    assert docker(~w(inspect --format) ++ ["{{.State.ExitCode}} {{.RestartCount}}", ctx.app]) ==
             "0 0"

    refute docker(~w(logs #{ctx.app})) =~ "spending:spending"
  end

  # Nobody can sign in without a Hub, so it is asked for from inside, by an App of its own.
  @pdf """
  Application.put_env(:spending, SpendingWeb.Endpoint, server: false)
  {:ok, _} = Application.ensure_all_started(:spending)
  alias Spending.{Category, Report, Totals}
  june = Date.range(~D[2026-06-01], ~D[2026-06-30])
  none = %{all: Decimal.new(0), moved: Decimal.new(0), rest: Decimal.new(0)}
  now = %Totals{currency: "USD", net: Decimal.new(-9), in: none, out: %{none | all: Decimal.new(9)}}
  row = %Report.Row{now: now, selection: %{}}
  category = %Category{name: "Łódź Café", icon: "basket", color: 1}
  report = %Report{currency: "USD", period: june, total: row, rest: row, merchants: [],
    months: [%{row | name: june}], categories: [%{row | category: category}]}
  user = %Spending.User{time_zone: "Etc/UTC", month_start: 1}
  pdf = SpendingWeb.ReportPDF.render(user, %{selection: %{period: june}, before: nil}, [report])
  IO.puts("PDF:" <> Base.encode64(IO.iodata_to_binary(pdf)))
  """

  test "makes a PDF with what is in it, writing nothing", ctx do
    made = docker(["exec", ctx.app, "bin/spending", "eval", @pdf])
    [_, pdf] = Regex.run(~r/PDF:(\S+)/, made)
    text = pdf |> Base.decode64!() |> Spending.PDFText.read()
    for part <- ["Łódź Café", "−$9.00", "Jun 1, 2026 to Jun 30, 2026"], do: assert(text =~ part)
  end

  # As above, but with a database, and through all that adding one does.
  @receipt """
  Application.put_env(:spending, SpendingWeb.Endpoint, server: false)
  {:ok, _} = Application.ensure_all_started(:spending)
  alias Spending.{Accounts, Instance, Receipts, Repo, User}
  true = Instance.await_ready(Instance.current(), 60_000)
  now = Spending.Clock.now()
  user = Repo.insert!(%User{sub: "ana", username: "ana", signed_in_at: now, inserted_at: now})
  {:ok, account} = Accounts.create(user, %{"name" => "Wallet", "currency" => "USD", "starting_balance_text" => "1"})
  today = DateTime.to_date(now)
  {:ok, transaction} = Accounts.save_transaction(user, Accounts.new_transaction!(user, account.id, today),
    %{"description" => "Kettle", "amount_text" => "40", "direction" => "debit", "date" => to_string(today)})
  File.write!("/tmp/kettle", "%PDF-1.4 kettle")
  {:ok, id} = Receipts.add(user, transaction.id, "/tmp/kettle")
  [receipt] = Receipts.list(user, transaction.id)
  IO.puts("KEPT:" <> id <> ":" <> File.read!(Receipts.path(receipt)))
  """

  test "keeps a receipt in its storage, which outlives the container", ctx do
    start_postgres(ctx)
    until(fn -> docker(~w(logs #{ctx.app})) =~ "database migrated" end)
    kept = docker(["exec", ctx.app, "bin/spending", "eval", @receipt])
    [_, id] = Regex.run(~r/KEPT:([0-9a-f-]{36}):%PDF-1.4 kettle/, kept)

    docker(~w(rm -f #{ctx.app}))
    start_app(ctx)
    assert docker(~w(exec #{ctx.app} cat #{@receipts}/#{id})) == "%PDF-1.4 kettle"
    # Only its owner may read it.
    assert docker(~w(exec #{ctx.app} stat -c %a:%u #{@receipts})) == "700:65534"
  end

  defp start_postgres(ctx) do
    docker(~w(run -d --name #{ctx.postgres} --network #{ctx.network} --network-alias postgres
         -e POSTGRES_USER=spending -e POSTGRES_PASSWORD=spending postgres:17-alpine))
  end

  defp port(ctx) do
    [_, port] = Regex.run(~r/:(\d+)/, docker(~w(port #{ctx.app} 8080)))
    String.to_integer(port)
  end

  defp get(ctx, path), do: Req.get!("http://127.0.0.1:#{port(ctx)}#{path}", retry: false)

  defp status(ctx, path) do
    get(ctx, path).status
  rescue
    Req.TransportError -> nil
  end

  defp docker(args) do
    case System.cmd("docker", args, stderr_to_stdout: true) do
      {output, 0} -> String.trim(output)
      {output, code} -> raise "docker #{Enum.join(args, " ")} exited with #{code}: #{output}"
    end
  end

  defp until(fun, tries \\ 300) do
    cond do
      fun.() ->
        :ok

      tries == 0 ->
        flunk("waited too long")

      true ->
        Process.sleep(200)
        until(fun, tries - 1)
    end
  end
end
