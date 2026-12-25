defmodule SpendingWeb.Selection do
  @moduledoc """
  The selection of `Spending.Totals` in the address of `/transactions`, so that
  every total opens the Transactions behind it: link one to `path/1`.
  """
  use SpendingWeb, :verified_routes
  alias Spending.Access

  @ways %{"in" => :in, "out" => :out}
  @moved %{"yes" => true, "no" => false}

  @doc "Where the Transactions of a selection are listed. It may have one Account at most."
  def path(%{period: period} = selection) do
    query =
      for {name, value} <- [
            from: period.first,
            to: period.last,
            account: List.first(selection[:accounts] || []),
            currency: selection[:currency],
            way: selection[:way],
            moved: text(@moved, selection[:moved])
          ],
          value != nil,
          do: {name, to_string(value)}

    ~p"/transactions?#{query}"
  end

  defp text(names, value),
    do: Enum.find_value(names, fn {text, v} -> if v == value, do: text end)

  @doc "The selection in an address, or nil if it has none that makes sense."
  def read(user, params) do
    with {:ok, from} <- date(params["from"]),
         {:ok, to} <- date(params["to"]),
         false <- Date.after?(from, to) do
      [
        currency: with(text when not is_binary(text) <- params["currency"], do: nil),
        way: @ways[params["way"]],
        moved: @moved[params["moved"]],
        accounts: with("" <> id <- params["account"], do: [Access.account!(user, id, :see).id])
      ]
      |> Enum.reject(fn {_, value} -> value == nil end)
      |> Map.new()
      |> Map.put(:period, Date.range(from, to))
    else
      _ -> nil
    end
  end

  @doc "Reads a date in an address."
  def date(text) when is_binary(text) do
    case Date.from_iso8601(text) do
      {:ok, %{year: year} = date} when year in 1900..2999 -> {:ok, date}
      _ -> :error
    end
  end

  def date(_), do: :error
end
