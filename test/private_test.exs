defmodule Spending.PrivateTest do
  @moduledoc "Every Account is Private: nobody else can see or change it, or anything in it."
  use SpendingWeb.AppCase, async: true

  setup do
    app = start_spending()
    ana = sign_in(app, "ana")
    account = add_account(ana, name: "Secret wallet", starting_balance: "10")
    transaction = add_transaction(ana, account, description: "Present", amount: "4")
    # Spending isn't told who is an Admin, so this is anyone else, Admins included.
    %{app: app, ana: ana, ben: sign_in(app, "ben"), account: account, transaction: transaction}
  end

  test "anyone else gets 404, as for one that doesn't exist", ctx do
    for path <- [
          ctx.account,
          ctx.account <> "/transactions/new",
          ctx.transaction,
          "/accounts/#{Ecto.UUID.generate()}",
          "/transactions/#{Ecto.UUID.generate()}",
          "/accounts/not-an-id",
          "/transactions/not-an-id"
        ] do
      assert {404, _, html} = assert_error_sent(404, fn -> get(ctx.ben, path) end)
      assert html =~ "it isn&#39;t yours to see", path
    end

    for path <- [ctx.account, ctx.transaction], do: assert(get(ctx.ana, path).status == 200)
  end

  test "anyone else's pages show no trace of it", %{ben: ben} do
    add_account(ben, name: "Ben's own")

    for path <- ["/", "/transactions"] do
      {:ok, _, html} = live(ben, path)
      assert html =~ "Ben&#39;s own"
      refute html =~ "Secret wallet"
      refute html =~ "Present"
    end
  end

  test "a page can't be made to change something other than what it shows", ctx do
    bens = add_account(ctx.ben, name: "Ben's own")
    bens_transaction = add_transaction(ctx.ben, bens, description: "Lunch", amount: "1")
    id = Path.basename(ctx.transaction)
    account_id = Path.basename(ctx.account)

    fields = %{
      "id" => id,
      "account_id" => account_id,
      "amount_text" => "9",
      "description" => "Taken",
      "date" => "2026-06-15",
      "direction" => "debit"
    }

    {:ok, view, _} = live(ctx.ben, bens_transaction)
    render_submit(view, "save", %{"id" => id, "transaction" => fields})
    {:ok, view, _} = live(ctx.ben, bens <> "/transactions/new")
    render_submit(view, "save", %{"account_id" => account_id, "transaction" => fields})
    {:ok, view, _} = live(ctx.ben, bens_transaction)
    render_click(view, "delete", %{"id" => id})

    {:ok, _, html} = live(ctx.ana, ctx.account)
    assert html =~ "$6.00"
    assert html =~ "Present"
    refute html =~ "Taken"
  end
end
