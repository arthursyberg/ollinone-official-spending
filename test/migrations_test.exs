defmodule Spending.MigrationsTest do
  use SpendingWeb.AppCase, async: true

  @moduletag :tmp_dir

  # A migration that fails if it ever runs twice on one database.
  setup %{tmp_dir: dir} do
    File.write!(Path.join(dir, "20260101000000_once.exs"), """
    defmodule Once#{System.unique_integer([:positive])} do
      use Ecto.Migration
      def up, do: execute("CREATE TABLE once AS SELECT 1 AS n")
    end
    """)

    %{config: [migrations_path: dir]}
  end

  # 302, to the Hub, once the database is ready.
  defp page, do: get(build_conn(), "/").status

  test "run at start", %{config: config} do
    app = start_spending(database: :empty, config: config)

    assert page() == 302
    assert TestDatabase.query!(app.database, "SELECT n FROM once") == [[1]]
  end

  test "starting again keeps what is there, empty or not", %{config: config} do
    app = start_spending(database: :empty, config: config)
    TestDatabase.query!(app.database, "DELETE FROM once")
    stop_spending(app)

    start_spending(database: app.database, config: config)

    assert page() == 302
    assert TestDatabase.query!(app.database, "SELECT n FROM once") == []
  end

  test "two starting at once on one database both get ready", %{config: config} do
    database = TestDatabase.create!(:empty)
    opts = [database: database, config: config, wait: false]
    apps = [start_spending(opts), start_spending(opts)]

    for app <- apps do
      use_app(app)
      assert page() == 302
    end
  end

  test "until they have run, pages ask to try again and health is fine", %{config: config} do
    database = TestDatabase.url!()
    opts = [database: database, wait: false]
    app = start_spending([config: [starting_wait_ms: 50] ++ config] ++ opts)

    conn = get(build_conn(), "/")
    assert conn.status == 503
    assert get_resp_header(conn, "retry-after") == ["5"]
    assert get(build_conn(), "/healthz").status == 200

    TestDatabase.appear!(database)

    assert Spending.Instance.await_ready(app.instance, 10_000)
    assert page() == 302
  end
end
