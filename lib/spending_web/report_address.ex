defmodule SpendingWeb.ReportAddress do
  @moduledoc """
  What a report is about, in the address of `/reports` and of its files, in the form
  there and in a saved report. Its Accounts, Categories, merchants and tags are as in
  `SpendingWeb.Selection`. A period such as `last_month` is another one next month.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Month, TimeZone}
  alias SpendingWeb.Selection

  @enforce_keys [:selection]
  defstruct [:selection, :before]

  @type t :: %__MODULE__{
          selection: Spending.Totals.selection(),
          before: Date.Range.t() | nil
        }

  @several ~w(account category merchant tag)
  @fields %{
    period: :string,
    from: :date,
    to: :date,
    account: :string,
    category: :string,
    merchant: :string,
    tag: :string,
    compare: :string,
    before_from: :date,
    before_to: :date
  }
  @names Enum.map(@fields, fn {name, _} -> Atom.to_string(name) end)
  @defaults %{"period" => "last_12", "compare" => "no"}

  # Every point of a chart is a month.
  @most_days 3660
  # A longer one is lost when signing in again (`SpendingWeb.Auth`).
  @most_bytes 1900

  def periods do
    [
      {gettext("This month"), "month"},
      {gettext("Last month"), "last_month"},
      {gettext("The last 12 months"), "last_12"},
      {gettext("This year"), "year"},
      {gettext("Last year"), "last_year"},
      {gettext("Other days"), "days"}
    ]
  end

  def comparisons do
    [
      {gettext("Nothing"), "no"},
      {gettext("The period before it"), "before"},
      {gettext("The same a year earlier"), "year"},
      {gettext("Other days"), "days"}
    ]
  end

  @doc "The fields that say something, from an address or, with lists, the form."
  @spec address(map) :: %{String.t() => String.t()}
  def address(params) do
    fields =
      for name <- @names,
          value = text(name, params[name]),
          value != "" and value != @defaults[name],
          into: %{},
          do: {name, value}

    # Days that are no longer asked for
    unused =
      if(fields["period"] == "days", do: [], else: ~w(from to)) ++
        if fields["compare"] == "days", do: [], else: ~w(before_from before_to)

    Map.drop(fields, unused)
  end

  defp text(_name, "" <> text), do: String.trim(text)

  defp text(name, values) when name in @several and is_list(values),
    do: values |> Enum.filter(&(is_binary(&1) and &1 != "")) |> Selection.join()

  defp text(_name, _), do: ""

  @doc "The address to show and check in the form."
  def change(address) do
    wrong = gettext("Choose one from the list")

    {%{period: @defaults["period"], compare: @defaults["compare"]}, @fields}
    |> cast(address, Map.keys(@fields), message: fn _, _ -> gettext("Check the date") end)
    |> validate_inclusion(:period, Enum.map(periods(), &elem(&1, 1)), message: wrong)
    |> validate_inclusion(:compare, Enum.map(comparisons(), &elem(&1, 1)), message: wrong)
    |> check_days(:period, :from, :to)
    |> check_days(:compare, :before_from, :before_to)
    |> check_size(address)
    |> Map.put(:action, :validate)
  end

  defp check_days(changeset, field, from, to) do
    if get_field(changeset, field) == "days" do
      changeset = validate_required(changeset, [from, to], message: gettext("Fill this in"))
      {first, last} = {get_field(changeset, from), get_field(changeset, to)}

      cond do
        changeset.errors[from] || changeset.errors[to] -> changeset
        first.year not in 1900..2999 -> add_error(changeset, from, gettext("Check the year"))
        last.year not in 1900..2999 -> add_error(changeset, to, gettext("Check the year"))
        Date.after?(first, last) -> add_error(changeset, to, before_first())
        Date.diff(last, first) > @most_days -> add_error(changeset, to, too_long())
        true -> changeset
      end
    else
      changeset
    end
  end

  defp before_first, do: gettext("This is before the first day")
  defp too_long, do: gettext("Choose ten years at most")

  defp check_size(changeset, address) do
    if address |> URI.encode_query() |> byte_size() > @most_bytes,
      do: add_error(changeset, :period, gettext("That is too much at once. Choose fewer.")),
      else: changeset
  end

  @doc "What the address from `change/1` asks for, or nil if it makes no sense."
  @spec read(Spending.User.t(), Ecto.Changeset.t()) :: t | nil
  def read(_user, %{valid?: false}), do: nil

  def read(user, changeset) do
    get = &get_field(changeset, &1)
    period = period(user, get)

    # As the Transactions behind it are asked for
    selection =
      Map.new(@several, &{&1, get.(String.to_existing_atom(&1))})
      |> Map.merge(%{
        "from" => Date.to_iso8601(period.first),
        "to" => Date.to_iso8601(period.last)
      })
      |> Selection.change([])
      |> then(&Selection.read(user, &1))

    # The Accounts of a Budget there isn't
    if selection[:accounts] == [], do: raise(Spending.Access.NotFound)
    selection && %__MODULE__{selection: selection, before: before(user, period, get)}
  end

  defp period(user, get) do
    today = TimeZone.today(user)
    month = Month.of(user, today)

    case get.(:period) do
      "month" -> month
      "last_month" -> Month.before(user, month)
      "last_12" -> Date.range(shift(user, month, 11).first, month.last)
      "year" -> year(today.year)
      "last_year" -> year(today.year - 1)
      "days" -> Date.range(get.(:from), get.(:to))
    end
  end

  defp year(year), do: Date.range(Date.new!(year, 1, 1), Date.new!(year, 12, 31))

  defp before(user, period, get) do
    case get.(:compare) do
      "no" -> nil
      "days" -> Date.range(get.(:before_from), get.(:before_to))
      "year" -> year_before(user, period)
      "before" -> just_before(user, period)
    end
  end

  defp year_before(user, period) do
    if user = whole_months(user, period),
      do: shift_months(user, period, 12),
      else: Date.range(Date.shift(period.first, year: -1), Date.shift(period.last, year: -1))
  end

  # As many months if it is whole ones, or else as many days
  defp just_before(user, period) do
    if user = whole_months(user, period) do
      shift_months(user, period, length(Month.all_of(user, period)))
    else
      last = Date.add(period.first, -1)
      Date.range(Date.add(last, -Date.diff(period.last, period.first)), last)
    end
  end

  # The User if the period is whole months of theirs, or as if they had those of the
  # calendar if it is whole ones of these, or else nil
  defp whole_months(user, period) do
    Enum.find([user, %{user | month_start: 1}], fn user ->
      Month.of(user, period.first).first == period.first and
        Month.of(user, period.last).last == period.last
    end)
  end

  defp shift_months(user, period, n) do
    [first, last] = for day <- [period.first, period.last], do: Month.of(user, day)
    Date.range(shift(user, first, n).first, shift(user, last, n).last)
  end

  defp shift(_user, month, 0), do: month
  defp shift(user, month, n), do: shift(user, Month.before(user, month), n - 1)
end
