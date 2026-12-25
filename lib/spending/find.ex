defmodule Spending.Find do
  @moduledoc "Finding one Transaction to link to another, in a query of `Spending.Access.transactions/2`."
  import Ecto.Query
  alias Spending.{Locale, Repo}

  @doc "The name a User sees, in a query of a Transaction and its edit."
  defmacro called(t, e) do
    quote do
      coalesce(
        unquote(e).merchant,
        coalesce(
          unquote(t).merchant_by_rule,
          coalesce(unquote(t).merchant, unquote(t).description)
        )
      )
    end
  end

  @doc """
  What merchant it is from, by the bank's name for it: two from one place are alike in
  this, whatever their User or a Rule calls them.
  """
  defmacro merchant(t) do
    quote do: fragment("lower(?)", coalesce(unquote(t).merchant, unquote(t).description))
  end

  @doc "Those with that in the name their User sees, or of that amount, whichever way it went."
  def by_text(query, search) do
    case Locale.parse(search) do
      {_, whole, decimals} ->
        amount = Decimal.new("0" <> whole <> "." <> decimals <> "0")
        where(query, [transaction: t], fragment("abs(?)", t.amount) == ^amount)

      :error ->
        where(
          query,
          [transaction: t, edit: e],
          fragment(
            "strpos(lower(?), lower(?)) > 0",
            called(t, e),
            ^search
          )
        )
    end
  end

  def newest_first(query),
    do: order_by(query, [transaction: t], desc: t.date, desc: t.inserted_at, desc: t.id)

  @doc "The newest `limit`, and whether there are more."
  def page(query, limit) do
    found = query |> newest_first() |> limit(^(limit + 1)) |> Repo.all()
    {Enum.take(found, limit), length(found) > limit}
  end
end
