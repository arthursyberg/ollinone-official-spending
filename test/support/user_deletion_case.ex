defmodule SpendingWeb.UserDeletionCase do
  @moduledoc """
  Ana (`ctx.ana`), whom the Hub deletes with `erase/2`, and Ben and Cem. Her Joint Account
  has a Lunch of $12.00, and $88.00 left. For all that a User can have, see
  `SpendingWeb.FullLifeCase`.
  """
  use ExUnit.CaseTemplate
  import Phoenix.ConnTest, only: [get: 2]
  import SpendingWeb.AppCase
  import SpendingWeb.PendingCase, only: [open: 2, query: 2, text: 1]
  alias Spending.Access.{Forbidden, NotFound}
  alias Spending.StandInHub

  @endpoint SpendingWeb.Endpoint

  using do
    quote do
      use SpendingWeb.BudgetCase, async: true
      import SpendingWeb.UserDeletionCase

      import SpendingWeb.ReceiptCase,
        only: [attach: 3, contents: 2, files: 1, png: 0, png: 1]

      setup :household
    end
  end

  def household(ctx) do
    [ben, cem] = for name <- ~w(ben cem), do: sign_in(ctx.app, name)
    joint = add_account(ctx.conn, name: "Joint", starting_balance: "100")
    fields = [description: "Lunch", amount: "12", date: "2026-06-10", category: "Eating out"]
    lunch = add_transaction(ctx.conn, joint, fields)
    Map.merge(ctx, %{ana: ctx.conn, ben: ben, cem: cem, joint: joint, lunch: lunch})
  end

  def erase(ctx, name \\ "ana") do
    sub = StandInHub.sub(ctx.app.hub, name)
    StandInHub.delete_user(ctx.app.hub, sub)
    send_notice(ctx.app, %{subject: sub}).status
  end

  @doc "What a page answers, or the error that becomes its answer"
  def look(conn, path) do
    get(conn, path).status
  rescue
    error in [NotFound, Forbidden] -> error.__struct__
  end

  def page(conn, path), do: conn |> open(path) |> query("main") |> text()
end
