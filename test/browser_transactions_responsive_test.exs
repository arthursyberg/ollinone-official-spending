defmodule Spending.BrowserTransactionsResponsiveTest do
  @moduledoc """
  Transactions and Accounts at phone sizes: touch bulk selection and undo, search and splits
  with long names and amounts, receipt upload from phone camera or photos, and keeping typed
  input when turning or resizing the window.
  """
  use SpendingWeb.BrowserCase, async: true

  import SpendingWeb.AppCase,
    only: [add_account: 2, add_category: 2, add_transaction: 3, sign_in: 2, start_spending: 1]

  import SpendingWeb.ReceiptCase, only: [png: 0]

  setup %{conn: conn} do
    app = start_spending(serve: true)
    ana = sign_in(app, "ana")
    %{app: app, ana: ana, conn: conn}
  end

  @tag :touch
  @tag viewport: %{width: 320, height: 568}
  test "several Transactions can be selected and changed with touch alone, and undone", %{
    app: app,
    ana: ana,
    conn: conn
  } do
    account = add_account(ana, name: "Checking")
    t1 = add_transaction(ana, account, description: "Coffee", amount: "4.50")
    t2 = add_transaction(ana, account, description: "Tea", amount: "3.25")
    add_transaction(ana, account, description: "Bagel", amount: "5.00")

    id1 = Path.basename(t1)
    id2 = Path.basename(t2)

    conn
    |> browser_sign_in(app, "ana")
    |> visit(app.url <> "/transactions")
    |> assert_live()
    |> click("#select-#{id1}")
    |> assert_has(".bulk", text: "Change 1 Transaction")
    |> click("#select-#{id2}")
    |> assert_has(".bulk", text: "Change 2 Transactions")
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
    |> fill_in("New name", with: "Morning Drink")
    |> select("Category", option: "Groceries")
    |> click(".bulk button[type=submit]")
    |> assert_has("[role=status]", text: "2 Transactions changed.")
    |> assert_has("#transactions", text: "Morning Drink", count: 2)
    |> click("#undo")
    |> assert_has("[role=status]", text: "Undone.")
    |> assert_has("#transactions", text: "Coffee")
    |> assert_has("#transactions", text: "Tea")
  end

  @tag viewport: %{width: 320, height: 568}
  test "search form, saved filters, and splits work at 320px with the longest names and amounts",
       %{
         app: app,
         ana: ana,
         conn: conn
       } do
    long_account = String.duplicate("LongAccount", 5)
    long_category = String.duplicate("LongCat", 7)
    long_tx = String.duplicate("VeryLongMerchantName", 4)

    account = add_account(ana, name: long_account)
    add_category(ana, name: long_category, color: "2")
    tx_path = add_transaction(ana, account, description: long_tx, amount: "999999999999.99")

    page =
      conn
      |> browser_sign_in(app, "ana")
      |> visit(app.url <> "/transactions")
      |> assert_live()
      |> click_button("More filters")
      |> assert_has("select[name='filter[account]']")
      |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
      |> fill_in("Name, note, amount, Category or tag", with: "VeryLongMerchantName")
      |> select("Account", option: long_account)
      |> assert_has("#transactions", text: long_tx)
      |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
      |> fill_in("Name to save this filter by", with: String.duplicate("Filter", 8))
      |> click_button("Save")
      |> assert_has("#filters .button")
      |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))

    page
    |> visit(app.url <> tx_path)
    |> assert_live()
    |> click_button("Split it")
    |> assert_has(".split")
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
    |> select("Category of part 1", option: long_category)
    |> fill_in("Amount of part 1", with: "100.00")
    |> click_button("Split off another part")
    |> assert_has(".split", count: 2)
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
  end

  @tag viewport: %{width: 320, height: 568}
  test "a receipt can be added from a phone's camera or photos", %{
    app: app,
    ana: ana,
    conn: conn
  } do
    account = add_account(ana, name: "Wallet")
    tx_path = add_transaction(ana, account, description: "Lunch", amount: "15")

    folder = Path.join(System.tmp_dir!(), "receipts-phone-#{Ecto.UUID.generate()}")
    File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf!(folder) end)
    photo = Path.join(folder, "camera.png")
    File.write!(photo, png())

    conn
    |> browser_sign_in(app, "ana")
    |> visit(app.url <> tx_path)
    |> assert_live()
    |> evaluate(
      "document.querySelector('#receipts input[type=file]').getAttribute('accept')",
      fn accept ->
        assert accept =~ "image/*"
        assert accept =~ ".pdf"
      end
    )
    |> upload("Add photos or PDFs, up to 10 MB each", photo)
    |> assert_has("#receipts li", text: "Photo", count: 1)
    |> evaluate("document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
  end

  @tag viewport: %{width: 320, height: 568}
  test "turning or resizing the window keeps what was typed", %{
    app: app,
    ana: ana,
    conn: conn
  } do
    account = add_account(ana, name: "Wallet")
    tx_path = add_transaction(ana, account, description: "Lunch", amount: "15")

    conn
    |> browser_sign_in(app, "ana")
    |> visit(app.url <> tx_path)
    |> assert_live()
    |> fill_in("What it was", with: "Typed Before Turn")
    |> resize(568, 320)
    |> evaluate(
      "document.querySelector('#transaction_description').value",
      &assert(&1 == "Typed Before Turn")
    )
    |> resize(1280, 800)
    |> evaluate(
      "document.querySelector('#transaction_description').value",
      &assert(&1 == "Typed Before Turn")
    )
  end

  defp resize(page, width, height) do
    PhoenixTest.Playwright.unwrap(page, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: page_id,
            method: :setViewportSize,
            params: %{viewportSize: %{width: width, height: height}}
          },
          5_000
        )

      if response[:error], do: raise("setViewportSize failed: #{inspect(response[:error])}")
      page
    end)
  end
end
