defmodule SpendingWeb.FullLifeCase do
  @moduledoc """
  A User who does all there is to do here, to be deleted: `use SpendingWeb.FullLifeCase,
  async: true`. `live_fully/1` is Dora (`ctx.conn`), `erase/1` deletes her as the Hub does,
  and `left/1` is what the database then has that wasn't there before her. Ben (`ctx.ben`)
  was there before.

  This looks into the database, which no other test does, as it is about what no page
  shows any more. It finds every table, column and file by itself. When a test here fails
  after you stored something new:

    * "Dora has nothing in ..." - let her have some in `live_fully/1`, as a User does.
    * Something is left though she shared no Account - give its table a foreign key that
      leads to her, or erase it in `Spending.UserDeletion`.
    * A column still has something in what stays of a Shared Account - empty it in
      `freeze/1` there. Only if those it is shared with could see it all along, add it to
      `@seen` in `test/user_deletion_columns_test.exs`.
  """
  use ExUnit.CaseTemplate
  import Phoenix.LiveViewTest
  import SpendingWeb.AlertCase, only: [choose: 2]
  import SpendingWeb.AppCase
  import SpendingWeb.BudgetCase, only: [add_budget: 4, share_budget: 3]
  import SpendingWeb.PendingCase
  import SpendingWeb.ReceiptCase, only: [attach: 3, png: 0, png: 1, take_away: 2]
  import SpendingWeb.SyncCase
  alias Spending.{StandInHub, StandInSimpleFIN, TestClock, TestDatabase}

  using do
    quote do
      use SpendingWeb.PendingCase, async: true
      import SpendingWeb.FullLifeCase
      import SpendingWeb.ReceiptCase, only: [files: 1, png: 1]
      setup :before_her
    end
  end

  # After the setup of `SpendingWeb.SyncCase`
  def before_her(ctx) do
    TestClock.set(ctx.app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ben = sign_in(ctx.app, "ben")
    bens = add_account(ben, name: "Bens")
    add_transaction(ben, bens, description: "Tea")
    attach(ben, page(ben, "Tea"), png("ben"))
    ctx = Map.merge(ctx, %{ben: ben, bens: bens, before: rows_by_table(ctx)})
    %{ctx | conn: sign_in(ctx.app, "dora")}
  end

  @doc "Dora lives fully, and shares two Accounts with Ben, who counts them in his totals."
  def share_fully(ctx) do
    paths = live_fully(ctx)
    for path <- paths, do: share(ctx.conn, path, "ben")

    for path <- paths,
        do: ctx.ben |> open(path) |> element("button", "Count it in my totals") |> render_click()

    %{paths: paths}
  end

  @doc """
  All of it, with "zqx" in whatever nobody but her ever sees. Returns the paths of an
  Account by hand and one of a bank's, to share.
  """
  def live_fully(ctx) do
    %{conn: dora, simplefin: sf} = ctx
    fund = %{symbol: "ZQX", description: "Zqx Fund", shares: "1", market_value: "5"}
    more = %{id: "HOL-1", created: 1, cost_basis: "0", purchase_price: "0", currency: "USD"}
    holdings = [Map.merge(fund, more)]
    StandInSimpleFIN.update_account(sf, ctx.account, name: "Zqxbank", holdings: holdings)
    StandInSimpleFIN.add_account(sf, ctx.bank, name: "Zqxold", balance: "3")
    buy(ctx, "ZQXBANK CORNER 0042", amount: "-30", on: ~D[2026-06-10])
    twin = hold(ctx, "ZQX DUPLICATE", "-20")
    connect(ctx)
    remove(ctx, twin)
    for amount <- ["-20", "-24"], do: buy(ctx, "ZQX DUPLICATE", amount: amount)
    add_rule(dora)
    buy(ctx, "ZQXRULED STORE", amount: "-8", on: ~D[2026-06-11])
    sync_now(ctx)

    card = account(dora, "Zqxbank")
    choices = %{chosen_name: "Card", group: "Zqxgroup"}
    dora |> open(card <> "/edit") |> form("#account", account: choices) |> render_submit()
    old = account(dora, "Zqxold")
    dora |> open(old <> "/delete") |> element("button", "Delete") |> render_click()

    add_category(dora, name: "Climbing")
    dora |> open("/categories") |> render_click("hide", %{"id" => category_id(dora, "Travel")})

    joint = add_account(dora, name: "Joint", starting_balance: "600")
    private = add_account(dora, name: "Zqxprivate", starting_balance: "10")
    add = &add_transaction(dora, &1, &2)
    add.(joint, description: "Lamp", amount: "50", date: "2026-06-08", category: "Climbing")
    split(dora, page(dora, "Lamp"))
    add.(joint, description: "Lamp", amount: "20", direction: "credit", date: "2026-06-09")
    # The other side of this one is in an Account that nobody else sees.
    add.(joint, description: "Sent", amount: "7", date: "2026-06-07")
    add.(private, description: "Zqxback", amount: "7", direction: "credit", date: "2026-06-07")

    for day <- ~w(2026-04-11 2026-05-11 2026-06-11),
        do: add.(joint, description: "Gym", amount: "15", date: day, category: "Health")

    bill = dora |> open("/bills") |> query("#bills li a") |> LazyHTML.attribute("href") |> hd()
    dora |> open(bill) |> form("#recurring", recurring: %{name: "Zqxbill"}) |> render_submit()

    goal = %{name: "Zqxgoal", amount_text: "10", account_ids: [Path.basename(joint)]}
    dora |> open("/goals/new") |> form("#goal", goal: goal) |> render_submit()

    home = %{name: "Zqxhome", amount_text: "5", date: "2026-06-01"}
    dora |> open("/possessions/new") |> form("#possession", possession: home) |> render_submit()

    search = open(dora, "/transactions?text=zqx&account=#{Path.basename(joint)}")
    search |> form("#save-filter", saved: %{name: "Zqxfilter"}) |> render_submit()

    budget = add_budget(dora, [joint, private], %{"Climbing" => "5"}, name: "Zqxbudget")
    share_budget(dora, budget, "ben")
    share(ctx.ben, ctx.bens, "dora")

    amounts = %{low: %{"USD" => "9000"}, large: %{"USD" => "4"}}
    choose(dora, on: ["", "low", "large"], amounts: amounts)
    open(dora, "/alerts")

    corner = page(dora, "Zqxbank Corner")
    fields = %{name: "Corner", note: "With Ben", tags_text: "food"}
    dora |> open(corner) |> form("#edit", edit: fields) |> render_submit()
    attach(dora, corner, png())
    attach(dora, corner, png("zqx"))
    take_away(dora, corner)

    ring = add.(joint, description: "Zqxring", amount: "90", date: "2026-06-12")
    fields = %{edit: %{hidden: "true", note: "Zqxsecret"}}
    dora |> open(ring) |> form("#transaction", transaction: fields) |> render_submit()

    duplicates = for row <- rows(dora), row.name =~ "Duplicate", do: row.path
    ExUnit.Assertions.assert(length(duplicates) == 3)

    for path <- duplicates,
        do: dora |> open(path) |> form("#edit", edit: %{hidden: "true"}) |> render_submit()

    [joint, card]
  end

  defp account(conn, name) do
    conn
    |> open("/")
    |> query("#accounts a")
    |> Enum.find(&(text(&1) =~ name))
    |> LazyHTML.attribute("href")
    |> hd()
  end

  defp add_rule(conn) do
    view = open(conn, "/rules/new")
    view |> form("#rule") |> render_change(%{"rule" => %{"splits_sort" => ["new"]}})
    split = %{"0" => %{category_id: option(view, "Gifts"), percent: "25"}}
    rule = %{text: "zqxruled", new_name: "Plants", tags_text: "green", splits: split}
    view |> form("#rule", rule: rule) |> render_submit()
    view |> element("#save-new") |> render_click()
  end

  defp split(conn, path) do
    view = open(conn, path)
    sort = %{"edit" => %{"splits_sort" => ["new"]}}
    view |> form("#transaction") |> render_change(%{"transaction" => sort})
    split = %{"0" => %{category_id: option(view, "Gifts"), amount_text: "15"}}
    view |> form("#transaction", transaction: %{edit: %{splits: split}}) |> render_submit()
  end

  def erase(ctx) do
    sub = StandInHub.sub(ctx.app.hub, "dora")
    StandInHub.delete_user(ctx.app.hub, sub)
    ExUnit.Assertions.assert(send_notice(ctx.app, %{subject: sub}).status == 204)
    # A job that had just begun ends by itself.
    until(fn -> not is_map_key(left(ctx), "oban_jobs") end)
  end

  @doc "What is in each table that wasn't there before her."
  def left(ctx) do
    known = for user <- ctx.before["users"], do: user["id"]

    for {table, rows} <- rows_by_table(ctx),
        # Jobs come by themselves for the others too.
        rows = Enum.reject(rows, &(table == "oban_jobs" and &1["args"]["user_id"] in known)),
        new = rows -- ctx.before[table],
        new != [],
        into: %{},
        do: {table, new}
  end

  def rows_by_table(ctx) do
    for {table, _} <- columns(ctx), into: %{} do
      rows = TestDatabase.query!(ctx.app.database, ~s[SELECT to_jsonb(t) FROM "#{table}" t])
      {table, for([row] <- rows, do: row)}
    end
  end

  @doc "Every table there is, with its columns, and whether each is `linked`: a key, or one to another table."
  def columns(ctx) do
    TestDatabase.query!(ctx.app.database, """
    SELECT c.relname, jsonb_agg(jsonb_build_object(
      'name', a.attname, 'type', format_type(a.atttypid, NULL),
      'linked', EXISTS (SELECT FROM pg_constraint k WHERE k.conrelid = c.oid
        AND k.contype IN ('f', 'p') AND a.attnum = ANY (k.conkey))))
    FROM pg_class c
    JOIN pg_attribute a ON a.attrelid = c.oid AND a.attnum > 0 AND NOT a.attisdropped
    WHERE c.relkind IN ('r', 'p') AND c.relnamespace NOT IN (
      SELECT oid FROM pg_namespace WHERE nspname LIKE 'pg_%' OR nspname = 'information_schema')
    GROUP BY 1
    """)
    |> Map.new(&List.to_tuple/1)
  end
end
