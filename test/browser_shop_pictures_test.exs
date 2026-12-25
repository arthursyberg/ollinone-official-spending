defmodule Spending.BrowserShopPicturesTest do
  @moduledoc """
  Takes the pictures the Shop shows, with an invented household in them:

      mix test --only shop test/browser_shop_pictures_test.exs

  It puts them in `screenshots/`, as `shop-*.png`, and changes nothing in the App
  Package: look at them, then copy those that are good to `apps/spending/screenshots/`.
  """
  use SpendingWeb.BrowserCase, async: true
  import Phoenix.ConnTest, only: [get: 2, html_response: 2]
  import Phoenix.LiveViewTest, only: [form: 3, live: 2, render_submit: 1]
  import SpendingWeb.BudgetCase, only: [add_budget: 4]
  alias SpendingWeb.{AppCase, SyncCase}

  @endpoint SpendingWeb.Endpoint
  @moduletag :shop
  @moduletag :still
  # The Overview's first two rows, whole
  @moduletag viewport: %{width: 1440, height: 854}

  @first ~D[2025-11-01]
  @today ~D[2026-10-19]

  # On the same day of every month: what the bank writes, the amount, and the Category
  # that the User gave it.
  @monthly [
    {1, "MAPLE COURT RENT", "-1240.00", "Housing › Rent or mortgage"},
    {4, "SUNNY YOGA STUDIO", "-42.00", "Health › Fitness"},
    {9, "LARKFIELD CITY POWER", "-94.30", "Utilities › Electricity"},
    {12, "MOONBEAM STREAMING", "-13.99", "Fun › Streaming"},
    {22, "FIBERLINE INTERNET", "-59.00", "Utilities › Internet"},
    {25, "POCKET WIRELESS", "-48.00", "Utilities › Phone"},
    {28, "MEADOW INSURANCE", "-86.50", "Fees and taxes › Insurance"}
  ]

  # About every so many days, for about so much
  @often [
    {4, "CORNER MARKET", 82, "Groceries"},
    {9, "GREEN BASKET GROCERY", 64, "Groceries"},
    {4, "THE COFFEE HOUSE", 8, "Eating out › Coffee"},
    {7, "NOODLE BAR", 52, "Eating out › Restaurants"},
    {11, "HILLSIDE FUEL", 58, "Car › Fuel"},
    {15, "PAGE TURNER BOOKS", 26, "Fun › Books"},
    {21, "RIVERSIDE PHARMACY", 21, "Health › Pharmacy"},
    {20, "THREADS AND CO CLOTHING", 110, "Shopping › Clothes"},
    {24, "TOY SHOP", 60, "Gifts › Presents"}
  ]

  @moduletag timeout: 600_000

  setup %{conn: conn} do
    app = start_spending(serve: true)
    maya = household(app)
    %{app: app, maya: maya, page: browser_sign_in(conn, app, "maya")}
  end

  test "pictures for the Shop", %{app: app, page: page} do
    for {name, path, part, mode} <- [
          {"overview", "/", nil, "light"},
          {"budgets", "/budgets", nil, "light"},
          {"bills", "/bills", nil, "light"},
          {"reports", "/reports", "Money flow", "light"},
          {"net-worth", "/net-worth", nil, "dark"}
        ] do
      page |> visit(app.url <> path) |> assert_live()

      evaluate(page, """
      (() => {
        document.documentElement.dataset.theme = "#{mode}"
        const part = [...document.querySelectorAll("section")]
          .find(section => section.querySelector("h2")?.textContent.trim() === "#{part}")
        if (part) scrollTo(0, part.getBoundingClientRect().top + scrollY - 20)
        return document.fonts.ready.then(() => true)
      })()
      """)

      PhoenixTest.Playwright.screenshot(page, "shop-#{name}.png", full_page: false)
    end
  end

  # Almost a year of it, with a sync every ten days, so that there is a history.
  defp household(app) do
    # The same every time
    :rand.seed(:exsss, {3, 14, 15})
    sf = app.simplefin
    union = StandInSimpleFIN.add_bank(sf, "Larkfield Credit Union")
    cards = StandInSimpleFIN.add_bank(sf, "Quill Cards")

    [checking, savings, loan] =
      for {name, balance} <- [
            {"Everyday Checking", "2640.55"},
            {"Rainy Day Savings", "4200.00"},
            {"Car Loan", "-9870.00"}
          ],
          do: StandInSimpleFIN.add_account(sf, union, name: name, balance: balance)

    card = StandInSimpleFIN.add_account(sf, cards, name: "Quill Rewards Card", balance: "-212.40")
    accounts = %{checking: checking, savings: savings, loan: loan, card: card}
    all = Enum.sort_by(every_month() ++ now_and_then(), &elem(&1, 3), Date)

    add = fn from, to ->
      for {account, text, amount, day} <- all,
          Date.after?(day, from) and not Date.after?(day, to),
          do:
            StandInSimpleFIN.add_transaction(sf, accounts[account],
              description: text,
              amount: amount,
              on: day
            )
    end

    at = &TestClock.set(app.clock, DateTime.new!(&1, ~T[15:20:00]))
    start = Date.add(@first, 40)
    add.(~D[2000-01-01], start)
    at.(start)
    maya = AppCase.sign_in(app, "maya")
    AppCase.connect_simplefin(maya, StandInSimpleFIN.setup_token(sf))

    # What there is gets its Category, from which the rest is learned.
    for {text, category} <-
          for({_, text, _, category} <- @monthly, do: {text, category}) ++
            for({_, text, _, category} <- @often, do: {text, category}),
        path <- links(maya, "/transactions?" <> URI.encode_query(text: text), "#transactions a"),
        do: categorize(maya, path, category)

    ctx = %{app: app, conn: maya, simplefin: sf}

    Date.range(start, @today, 10)
    |> Enum.concat([@today])
    |> Enum.uniq()
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.each(fn [from, to] ->
      add.(from, to)
      before = SyncCase.asked(ctx)
      at.(to)
      AppCase.until(fn -> SyncCase.asked(ctx) > before end)
      SyncCase.settle(ctx)
    end)

    plans(maya)
    maya
  end

  defp every_month do
    for n <- 0..11,
        first = Date.shift(@first, month: n),
        {day, account, text, amount} <-
          for({day, text, amount, _} <- @monthly, do: {day, :checking, text, amount}) ++
            [
              {1, :checking, "BRIGHTSIDE DESIGN PAYROLL", "1985.00"},
              {15, :checking, "BRIGHTSIDE DESIGN PAYROLL", "1985.00"},
              {3, :checking, "TRANSFER TO SAVINGS", "-350.00"},
              {3, :savings, "TRANSFER FROM CHECKING", "350.00"},
              {16, :checking, "CAR LOAN PAYMENT", "-265.00"},
              {16, :loan, "LOAN PAYMENT RECEIVED", "265.00"},
              {18, :checking, "QUILL CARDS PAYMENT", "-#{1560 + n * 3}.00"},
              {18, :card, "PAYMENT THANK YOU", "#{1560 + n * 3}.00"}
            ],
        date = Date.add(first, day - 1),
        not Date.after?(date, @today),
        do: {account, text, amount, date}
  end

  defp now_and_then do
    shops =
      for {every, text, about, _} <- @often,
          day <-
            Stream.iterate(:rand.uniform(every), &(&1 + max(1, every + :rand.uniform(5) - 3)))
            |> Enum.take_while(&(&1 <= Date.diff(@today, @first))) do
        cents = round(about * 100 * (0.6 + 0.8 * :rand.uniform()))
        {:card, text, "-" <> Decimal.to_string(Decimal.new(1, cents, -2)), Date.add(@first, day)}
      end

    [{:card, "HILLTOP DENTAL CLINIC", "-145.00", ~D[2026-10-07]} | shops]
  end

  defp plans(maya) do
    accounts = paths(maya)

    limits = %{
      "Groceries" => "850",
      "Eating out" => "240",
      "Car" => "220",
      "Shopping" => "180",
      "Fun" => "80",
      "Health" => "250",
      "Gifts" => "100"
    }

    both = [accounts["Everyday Checking"], accounts["Quill Rewards Card"]]
    add_budget(maya, both, limits, name: "Home")

    treats = %{"Eating out › Coffee" => "50", "Fun › Books" => "40", "Gifts › Presents" => "60"}
    add_budget(maya, both, treats, name: "Little treats")

    for {name, amount, date} <- [
          {"Rainy days", "6500", nil},
          {"Lake house week", "2800", "2027-07-01"}
        ] do
      savings = Path.basename(accounts["Rainy Day Savings"])
      goal = %{name: name, amount_text: amount, account_ids: [savings]}
      {:ok, view, _} = live(maya, "/goals/new")
      goal = if date, do: Map.put(goal, :date, date), else: goal
      view |> form("#goal", goal: goal) |> render_submit()
    end
  end

  defp categorize(conn, path, category) do
    {:ok, view, _} = live(conn, path)
    id = AppCase.option(view, category)
    view |> form("#edit", edit: %{category_id: id}) |> render_submit()
  end

  defp paths(conn) do
    for name <- ["Everyday Checking", "Rainy Day Savings", "Quill Rewards Card"], into: %{} do
      page = conn |> get("/") |> html_response(200) |> LazyHTML.from_document()
      a = page |> LazyHTML.query("#accounts a") |> Enum.find(&(LazyHTML.text(&1) =~ name))
      {name, a |> LazyHTML.attribute("href") |> hd()}
    end
  end

  defp links(conn, path, selector) do
    conn
    |> get(path)
    |> html_response(200)
    |> LazyHTML.from_document()
    |> LazyHTML.query(selector)
    |> LazyHTML.attribute("href")
  end
end
