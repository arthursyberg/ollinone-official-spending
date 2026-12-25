defmodule Spending.Locale do
  @moduledoc """
  How the User writes amounts, numbers, dates and times: as their browser's language does,
  which it says at every page load (`SpendingWeb.Auth`). It belongs to the process, like a
  Gettext locale. The texts around them are `gettext`'s, and English for now.

  `priv/locales.json` has every locale the CLDR knows, written by `scripts/locales.mjs`. A
  locale has only what differs from the one it is looked up in next: `de-AT` in `de`, and
  that in `en`. In it:

    * `decimal` and `group` are the marks in a number. Groups are of three digits, but
      from the `second` on of that many, and only numbers with at least `least` digits
      have any.
    * `positive`, `negative` and `percent` are where the number (`#`) and the currency
      (`¤`) go, and `symbols` what currencies are called, if not by their code.
    * `day`, `short_day` and `month` have a text for each month of the year.
    * `weekdays` begin with Monday, and `week_start` is the first of a week, from 1.
  """
  @path "priv/locales.json"
  @external_resource @path

  # Tests add one that marks what came through here.
  @locales @path
           |> File.read!()
           |> Jason.decode!()
           |> Map.merge(Application.compile_env(:spending, :more_locales, %{}))

  @names Map.new(@locales, fn {tag, _} -> {String.downcase(tag), tag} end)

  @doc "The first language in an `Accept-Language` header that is known here."
  @spec read(String.t() | nil) :: String.t()
  def read(nil), do: "en"

  def read(header) do
    header
    |> String.split(",")
    |> Enum.take(20)
    |> Enum.map(fn part ->
      [tag | quality] = part |> String.downcase() |> String.split(";")
      {String.trim(tag), quality(quality)}
    end)
    |> Enum.sort_by(&elem(&1, 1), :desc)
    |> Enum.find_value("en", fn {tag, _} -> known(tag) end)
  end

  defp quality([quality | _]) do
    with "q=" <> number <- String.trim(quality),
         {q, _} <- Float.parse(number),
         do: q,
         else: (_ -> 1)
  end

  defp quality([]), do: 1

  defp known(tag), do: @names[tag] || with(up when up != nil <- parent(tag), do: known(up))

  defp parent(tag) do
    case tag |> String.split("-") |> Enum.drop(-1) do
      [] -> nil
      parts -> Enum.join(parts, "-")
    end
  end

  @doc "From here on, this process writes as `locale` does, one from `read/1`."
  def put(locale), do: Process.put(__MODULE__, locale)

  @spec current() :: String.t()
  def current, do: Process.get(__MODULE__, "en")

  defp get(field), do: get(current(), field)

  defp get(locale, field) do
    case @locales[locale] do
      %{^field => value} -> value
      _ -> get(parent(locale) || "en", field)
    end
  end

  @doc """
  An amount, from its digits without a sign. `name` is what to call a currency that has no
  symbol, and `unit` goes with the number, such as a K for thousands.
  """
  def amount(whole, decimals, negative, currency, name, unit \\ "") do
    pattern = get(if(negative, do: "negative", else: "positive"))
    symbol = symbol(current(), currency) || name

    # Letters don't touch the number.
    pattern =
      pattern
      |> then(&if(symbol =~ ~r/\p{L}\.?$/u, do: String.replace(&1, "¤#", "¤\u00A0#"), else: &1))
      |> then(&if(symbol =~ ~r/^\p{L}/u, do: String.replace(&1, "#¤", "#\u00A0¤"), else: &1))

    # Not one after the other, as a name may have such a mark in it.
    String.replace(pattern, ["¤", "#"], fn
      "¤" -> symbol
      "#" -> digits(whole, decimals) <> unit
    end)
  end

  defp symbol(locale, currency) do
    get_in(@locales, [Access.key(locale, %{}), "symbols", currency]) ||
      if(locale != "en", do: symbol(parent(locale) || "en", currency))
  end

  @doc "A number, from its digits without a sign."
  def digits(whole, decimals) do
    grouped = if String.length(whole) < get("least"), do: whole, else: group(whole)
    join(grouped, decimals)
  end

  defp group(whole) do
    {rest, last} = String.split_at(whole, -3)
    rest = Regex.replace(~r/\B(?=(\d{#{get("second")}})+$)/, rest, get("group"))
    if rest == "", do: last, else: rest <> get("group") <> last
  end

  @doc "The same without groups, as in a field to type in."
  def join(whole, ""), do: whole
  def join(whole, decimals), do: whole <> get("decimal") <> decimals

  @doc "A whole number."
  @spec integer(integer) :: String.t()
  def integer(number) do
    sign = if number < 0, do: "−", else: ""
    sign <> digits(number |> abs() |> Integer.to_string(), "")
  end

  @doc "So many percent, of a whole number or one written as text."
  def percent(number) when is_integer(number), do: number |> integer() |> percent()
  def percent(number), do: String.replace(get("percent"), "#", number)

  @doc """
  What a User typed as a number, as `{sign, whole, decimals}` with only digits in the last
  two, or `:error`.
  """
  @spec parse(String.t()) :: {String.t(), String.t(), String.t()} | :error
  def parse(text) do
    # There are several of each, and keyboards have only one.
    group = get("group")

    groups =
      Enum.find(["\u00A0 ", "'’"], group, &String.contains?(&1, group))
      |> then(&if(group == "", do: "(?!)", else: "[" <> Regex.escape(&1) <> "]"))

    decimal = Regex.escape(get("decimal"))
    second = get("second")

    pattern =
      ~r/\A([-−]?)(\d{1,12}|\d{1,3}(?:#{groups}\d{#{second}}){0,5}#{groups}\d{3}|(?=#{decimal}))(?:#{decimal}(\d+))?\z/u

    case Regex.run(pattern, String.trim(text)) do
      [_, sign, whole | decimals] ->
        whole = String.replace(whole, ~r/\D/u, "")

        if String.length(whole) <= 12,
          do: {if(sign == "", do: "", else: "-"), whole, Enum.join(decimals)},
          else: :error

      nil ->
        :error
    end
  end

  @doc "A date: `Jun 15, 2026`."
  def day(date), do: date("day", date)

  @doc "A date without its year: `Jun 15`."
  def short_day(date), do: date("short_day", date)

  @doc "A month of the calendar: `Jun 2026`."
  def month(date), do: date("month", date)

  defp date(kind, %{year: year, month: month, day: day}) do
    text = &(&1 |> Integer.to_string() |> String.pad_leading(&2, "0"))

    fill(Enum.at(get(kind), month - 1), %{
      "{d}" => text.(day, 1),
      "{dd}" => text.(day, 2),
      "{y}" => text.(year, 1),
      "{yy}" => year |> rem(100) |> text.(2)
    })
  end

  @doc "A time of the day: `3:04 PM`."
  def time(%{hour: hour, minute: minute}) do
    halves = get("halves")
    shown = if halves, do: rem(hour + 11, 12) + 1, else: hour
    text = &(&1 |> Integer.to_string() |> String.pad_leading(&2, "0"))

    fill(get("time"), %{
      "{h}" => text.(shown, 1),
      "{hh}" => text.(shown, 2),
      "{m}" => text.(minute, 2),
      "{half}" => halves && Enum.at(halves, div(hour, 12))
    })
  end

  defp fill(text, values), do: String.replace(text, ~r/\{\w+\}/, &values[&1])

  @doc "The day a week starts on, as `Date.beginning_of_week/2` takes it."
  def week_start do
    ~w(monday tuesday wednesday thursday friday saturday sunday)a
    |> Enum.at(get("week_start") - 1)
  end

  @doc "The weekday of a date, in short: `Mon`."
  def weekday(date), do: Enum.at(get("weekdays"), Date.day_of_week(date) - 1)
end
