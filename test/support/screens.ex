defmodule SpendingWeb.Screens do
  @moduledoc """
  Every screen there is, for the tests that look at all of them (`test/browser_screens_*`
  and `test/polish_*`). The list comes from the router, so a new page is on it by
  itself. `fill/2` makes a User with a `size` of data, and `addresses/2` finds their pages:
  those without an id, and for those with one, whatever a link leads to.

  When a test says that no link leads to a new page, let `fill/2` make what it is about in
  `:small`, as a User does.
  """
  import ExUnit.Assertions
  import Phoenix.ConnTest, only: [get: 2, html_response: 2]
  import Phoenix.LiveViewTest
  import SpendingWeb.AppCase
  import SpendingWeb.BudgetCase, only: [add_budget: 4]
  import SpendingWeb.ReconnectCase, only: [accounts: 1]
  import SpendingWeb.SyncCase, only: [sync_after: 2]
  alias Spending.{StandInHub, StandInSimpleFIN, TestClock}
  alias SpendingWeb.{FullLifeCase, SpeedCase}

  @endpoint SpendingWeb.Endpoint

  # What only shows when it is asked for in the address, which is a screen too
  @asked ~w(/transactions?account=all&least=1 /transactions?text=nothing-has-this /?month=2020-01-01
            /reports?compare=before /year-in-review?year=2025 /bills?month=2027-01-01)

  @doc "The live pages in the router."
  def routes do
    for %{verb: :get, path: path} = route <- SpendingWeb.Router.__routes__(),
        is_map_key(route.metadata, :phoenix_live_view),
        do: path
  end

  @doc "Those the User has, each with an address."
  def addresses(user, size) do
    {with_id, without} = Enum.split_with(routes(), &(&1 =~ ":"))
    found = find(user.conn, without ++ user.also, with_id, %{}, 3)

    if size == :small do
      missing = with_id -- Map.keys(found)
      assert missing == [], "no link leads to #{inspect(missing)}: see SpendingWeb.Screens"
    end

    ids = for {_, path} <- Enum.sort(found), do: path
    without ++ if(size == :empty, do: [], else: @asked) ++ Enum.uniq(user.also ++ ids)
  end

  # Follows links until there is one to every page, or no more of them.
  defp find(_conn, _paths, _routes, found, 0), do: found

  defp find(conn, paths, routes, found, deeper) do
    links =
      paths
      |> Task.async_stream(&links(conn, &1), timeout: 60_000)
      |> Enum.flat_map(fn {:ok, links} -> links end)
      |> Enum.uniq()

    new =
      for link <- links, route = route(link), route in routes, reduce: %{} do
        new -> Map.put_new(new, route, link)
      end

    found = Map.merge(new, found)
    find(conn, Map.values(new) -- paths, routes, found, deeper - 1)
  end

  defp links(conn, path) do
    conn
    |> get(path)
    |> html_response(200)
    |> LazyHTML.from_document()
    |> LazyHTML.query("a[href^='/']")
    |> LazyHTML.attribute("href")
  end

  @doc "The router pattern for a concrete path."
  def route(link) do
    case Phoenix.Router.route_info(SpendingWeb.Router, "GET", URI.parse(link).path, "") do
      %{route: route} -> route
      :error -> nil
    end
  end

  @doc """
  A User with that much: `:empty`, who just came, `:small`, who has some of everything, or
  `:large`, with ten years of Transactions, the longest names and the largest amounts.
  `also` are pages of theirs that no other has the like of.
  """
  def fill(app, :empty), do: %{name: "ana", conn: sign_in(app, "ana"), also: []}

  def fill(app, :small) do
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank, name: "Checking", balance: "100")

    ctx =
      FullLifeCase.before_her(%{
        app: app,
        conn: nil,
        simplefin: app.simplefin,
        bank: bank,
        account: account
      })

    dora = ctx.conn
    FullLifeCase.live_fully(ctx)

    # Two that SimpleFIN no longer lists, and one of them is said to be closed.
    add = &StandInSimpleFIN.add_account(app.simplefin, bank, name: &1, balance: "5")
    unlisted = Enum.map(["Zqxclosed", "Zqxmissing"], add)
    sync_after(ctx, hour: 6)
    for id <- unlisted, do: StandInSimpleFIN.list_account(app.simplefin, id, false)
    sync_after(ctx, hour: 6)

    [closed, missing] =
      for {"Zqx" <> n, path} <- accounts(dora), n in ~w(closed missing), do: path

    dora |> once(closed) |> element("button", "It is closed") |> render_click()

    # An Account of each kind that has something of its own, and one of a Deleted User
    loan = add_account(dora, name: "Car Loan", starting_balance: "-8000")
    # What a loan has of its own is asked once it is one.
    for choices <- [
          %{chosen_kind: "loan"},
          %{interest_rate_text: "6.25", monthly_payment_text: "300"}
        ] do
      {:ok, view, _} = live(dora, loan <> "/edit")
      view |> form("#account", account: choices) |> render_submit()
    end

    add_account(dora, name: "Euros", currency: "EUR", starting_balance: "1200")
    add_transaction(dora, loan, description: "Lunch", amount: "12", category: "Eating out")

    cem = sign_in(app, "cem")
    frozen = add_account(cem, name: "Cems", starting_balance: "70")
    gone = add_transaction(cem, frozen, description: "Bread", amount: "3")
    share(cem, frozen, "dora")
    sub = StandInHub.sub(app.hub, "cem")
    StandInHub.delete_user(app.hub, sub)
    204 = send_notice(app, %{subject: sub}).status

    {:ok, view, _} = live(dora, "/accounts/" <> Path.basename(ctx.bens))
    assert render(view) =~ "Bens"
    %{name: "dora", conn: dora, also: [frozen, gone, loan, closed, missing, ctx.bens]}
  end

  def fill(app, :large) do
    TestClock.set(app.clock, ~U[2026-06-15 12:00:00.000000Z])
    ana = sign_in(app, "ana")
    most = "999999999999.99"

    # One that breaks between words, and one that has none
    names = fn start ->
      ["#{start}#{String.duplicate(" Longzqx.", 9)}", String.duplicate("#{start}Unbrzqxn", 7)]
      |> Enum.map(&String.slice(&1, 0, 100))
    end

    accounts =
      for name <- Enum.flat_map(1..6, &names.("A#{&1}zqx")),
          do: add_account(ana, name: name, starting_balance: most)

    [long | _] = accounts
    # After the others, as a new Budget has the currency of the first Account.
    TestClock.advance(app.clock, second: 1)
    add_account(ana, name: "Euros", currency: "EUR", starting_balance: most)

    {:ok, view, _} = live(ana, long <> "/edit")
    group = String.duplicate("Gzqxp", 10)
    view |> form("#account", account: %{group: group}) |> render_submit()

    for {name, n} <- Enum.with_index(names.("Shopzqx")) do
      fields = [
        description: String.duplicate(name, 2),
        amount: most,
        category: "Travel"
      ]

      path = add_transaction(ana, long, fields)
      {:ok, view, _} = live(ana, path)
      tags = Enum.map_join(1..12, ", ", &"zqxtag zqx#{&1}#{n}")
      note = String.duplicate("Zqx longzqx notezqx. ", 95)

      view
      |> form("#transaction", transaction: %{edit: %{note: note, tags_text: tags}})
      |> render_submit()
    end

    for {name, n} <- Enum.with_index(Enum.flat_map(1..8, &names.("C#{&1}zqx"))) do
      name = String.slice(name, 0, 50)
      add_category(ana, name: name, color: to_string(rem(n, 7) + 1))
      # Many bills, and more spent this month in each
      for day <- ~w(2026-04 2026-05 2026-06), n < 14 do
        fields = [description: "Billzqx #{name}", amount: "#{n + 1}0000", date: "#{day}-#{n + 1}"]
        add_transaction(ana, long, dated(fields, category: name))
      end
    end

    # Last, as it is quick to add to little only.
    %{accounts: [checking, card]} = SpeedCase.ten_years(%{app: app})
    {:ok, view, _} = live(ana, checking <> "/edit")
    view |> form("#account", account: %{group: group}) |> render_submit()

    limits = Map.new(~w(Groceries Housing Car Gifts Travel Fun Health), &{&1, most})
    for name <- names.("Budgetzqx"), do: add_budget(ana, [checking, card], limits, name: name)

    for name <- Enum.flat_map(1..4, &names.("Goalzqx#{&1}")) do
      goal = %{name: name, amount_text: most, account_ids: [Path.basename(long)]}
      {:ok, view, _} = live(ana, "/goals/new")
      view |> form("#goal", goal: goal) |> render_submit()
      home = %{name: name, amount_text: most, date: "2026-06-01"}
      {:ok, view, _} = live(ana, "/possessions/new")
      view |> form("#possession", possession: home) |> render_submit()
    end

    %{name: "ana", conn: ana, also: [long, Enum.at(accounts, 1), checking]}
  end

  defp dated(fields, more) do
    Keyword.merge(
      Keyword.update!(fields, :date, fn text ->
        [year, month, day] = String.split(text, "-")
        "#{year}-#{month}-#{String.pad_leading(day, 2, "0")}"
      end),
      more
    )
  end
end
