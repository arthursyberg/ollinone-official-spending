defmodule SpendingWeb.Selection do
  @moduledoc """
  The selection of `Spending.Totals` in the address of `/transactions`, so that
  every total opens the Transactions behind it: link one to `path/1`. It is also
  what the form there searches by, and what `Spending.SavedFilters` keeps.

  An address has one or several Accounts, or `all` that the User can see, or else
  those in their own totals (`counted`, or nothing). Those that a Budget of the User's
  covers are `{:budget, id}` for `path/1`. It may have several Categories, merchants and
  tags too, one on each line (`join/1`). No Category is `none`.
  """
  use SpendingWeb, :verified_routes
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Access, Budgets, Locale, Money}

  @ways %{"in" => :in, "out" => :out}
  @moved %{"yes" => true, "no" => false}

  @fields %{
    text: :string,
    from: :date,
    to: :date,
    account: :string,
    category: :string,
    merchant: :string,
    tag: :string,
    least: :string,
    most: :string,
    way: :string,
    moved: :string,
    everyday: :string,
    currency: :string,
    review: :string
  }
  @names Enum.map(@fields, fn {name, _} -> Atom.to_string(name) end)

  # Without a first or last day
  @first ~D[1900-01-01]
  @last ~D[2999-12-31]

  @doc "Where the Transactions of a selection are listed."
  def path(selection) do
    period = selection[:period] || Date.range(@first, @last)

    account =
      case selection[:accounts] do
        nil -> nil
        :seen -> "all"
        {:budget, id} -> "budget:" <> id
        ids -> join(ids)
      end

    address(%{
      "text" => selection[:text],
      "from" => if(period.first != @first, do: Date.to_iso8601(period.first)),
      "to" => if(period.last != @last, do: Date.to_iso8601(period.last)),
      "account" => account,
      "category" => join(selection[:categories]),
      "merchant" => join(selection[:merchants]),
      "tag" => join(selection[:tags]),
      "least" => plain(selection[:least]),
      "most" => plain(selection[:most]),
      "way" => text(@ways, selection[:way]),
      "moved" => text(@moved, selection[:moved]),
      "everyday" => if(selection[:everyday], do: "yes"),
      "currency" => selection[:currency],
      "review" => if(selection[:to_review], do: "yes")
    })
    |> to_path()
  end

  @doc "Several of a kind as one field of an address, which `split/1` reads."
  def join(nil), do: nil
  def join(values), do: Enum.map_join(values, "\n", &(&1 || "none"))

  def split(nil), do: []
  def split(text), do: text |> String.split("\n", trim: true) |> Enum.uniq()

  defp plain(amount), do: amount && Decimal.to_string(amount, :normal)

  defp text(names, value),
    do: Enum.find_value(names, fn {text, v} -> if v == value, do: text end)

  @doc "What was typed in the form, as an address says it: with its amounts the same for everyone."
  def typed(params) do
    for {name, text} <- params, into: %{} do
      with true <- name in ["least", "most"], {sign, whole, decimals} <- Locale.parse(text) do
        {name, sign <> whole <> if(decimals == "", do: "", else: "." <> decimals)}
      else
        _ -> {name, text}
      end
    end
  end

  # The other way round
  defp shown(name, text) when name in ["least", "most"] do
    if text =~ ~r/\A-?\d*\.\d+\z/ do
      [whole, decimals] = String.split(text, ".")
      Locale.join(whole, decimals)
    else
      text
    end
  end

  defp shown(_, text), do: text

  @doc "What an address, or the form, really says: the fields that are filled in."
  @spec address(map) :: %{String.t() => String.t()}
  def address(params) do
    address =
      for name <- @names,
          is_binary(params[name]),
          value = String.trim(params[name]),
          value != "",
          into: %{},
          do: {name, value}

    # That is everything there is.
    if address == %{"account" => "all"}, do: %{}, else: address
  end

  @doc "The path of `address/1`."
  def to_path(address), do: ~p"/transactions?#{address}"

  @doc """
  The search in an address, or in the form once `typed/1`, to show and check. `accounts` are those
  the User can see, whose currencies say how amounts are written.
  """
  def change(params, accounts) do
    wrong = gettext("Choose one from the list")

    currency =
      accounts |> Enum.map(& &1.currency) |> Enum.max_by(&Money.decimals/1, fn -> "USD" end)

    account = if address(params) == %{}, do: "all", else: "counted"

    {%{account: account}, Map.merge(@fields, %{low: :decimal, high: :decimal})}
    |> cast(
      for(
        {name, "" <> _ = value} <- params,
        name in @names,
        into: %{},
        do: {name, shown(name, value)}
      ),
      Map.keys(@fields),
      message: fn field, _ ->
        if field in [:from, :to], do: gettext("Check the date"), else: wrong
      end
    )
    |> update_change(:text, &(&1 && String.trim(&1)))
    |> validate_length(:text, max: 200, message: gettext("This is too long"))
    |> validate_inclusion(:way, Map.keys(@ways), message: wrong)
    |> validate_inclusion(:moved, Map.keys(@moved), message: wrong)
    |> validate_inclusion(:everyday, ["yes"], message: wrong)
    |> validate_inclusion(:review, ["yes"], message: wrong)
    |> validate_change(:from, &check_year/2)
    |> validate_change(:to, &check_year/2)
    |> check_days()
    |> Money.cast_amount(:least, :low, currency)
    |> Money.cast_amount(:most, :high, currency)
    |> check_range()
    |> Map.put(:action, :validate)
  end

  defp check_year(field, date),
    do: if(date.year in 1900..2999, do: [], else: [{field, gettext("Check the year")}])

  defp check_days(changeset) do
    {from, to} = {get_field(changeset, :from), get_field(changeset, :to)}

    if from && to && Date.after?(from, to),
      do: add_error(changeset, :to, gettext("This is before the first day")),
      else: changeset
  end

  defp check_range(changeset) do
    {low, high} = {get_field(changeset, :low), get_field(changeset, :high)}

    if low && high && Decimal.gt?(low, high),
      do: add_error(changeset, :most, gettext("Write at least as much as the lowest amount")),
      else: changeset
  end

  @doc "The selection of a search from `change/2`, or nil if it has none, or none that makes sense."
  def read(user, changeset) do
    if changeset.valid? and address(changeset.params) != %{} do
      get = &get_field(changeset, &1)

      [
        text: get.(:text),
        period: period(get.(:from), get.(:to)),
        accounts: accounts(user, get.(:account)),
        categories: some(for id <- split(get.(:category)), do: category(user, id)),
        merchants: some(split(get.(:merchant))),
        tags: some(split(get.(:tag))),
        least: get.(:low),
        most: get.(:high),
        way: @ways[get.(:way)],
        moved: @moved[get.(:moved)],
        everyday: if(get.(:everyday), do: true),
        currency: get.(:currency),
        to_review: if(get.(:review), do: true)
      ]
      |> Enum.reject(fn {_, value} -> value == nil end)
      |> Map.new()
    end
  end

  defp period(nil, nil), do: nil
  defp period(from, to), do: Date.range(from || @first, to || @last)

  defp accounts(_user, "counted"), do: nil
  defp accounts(_user, "all"), do: :seen
  defp accounts(user, "budget:" <> id), do: Budgets.account_ids(user, id)
  defp accounts(user, ids), do: for(id <- split(ids), do: Access.account!(user, id, :see).id)

  defp category(_user, "none"), do: nil
  defp category(user, id), do: Access.category!(user, id, :see).id

  defp some([]), do: nil
  defp some(values), do: values

  @doc "The first and last day of a selection, each nil if there is none."
  def days(%{period: period}),
    do: {if(period.first != @first, do: period.first), if(period.last != @last, do: period.last)}

  def days(_), do: {nil, nil}

  @doc "Whether it is a search, rather than what is behind a total."
  def search?(selection),
    do:
      selection[:accounts] == :seen or
        Enum.any?(~w(text categories merchants tags least most to_review)a, &selection[&1])

  @doc "Reads a date in an address."
  def date(text) when is_binary(text) do
    case Date.from_iso8601(text) do
      {:ok, %{year: year} = date} when year in 1900..2999 -> {:ok, date}
      _ -> :error
    end
  end

  def date(_), do: :error
end
