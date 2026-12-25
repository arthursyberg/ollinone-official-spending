defmodule Spending.Money do
  @moduledoc """
  Amounts are `Decimal`s, never floats, in the currency of their Account.
  Different currencies are never added up. Add up in SQL, which keeps every
  digit; `Decimal` rounds to 28. They are written and read as `Spending.Locale` says.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.Locale

  # ISO 4217, by how many decimals each has.
  @currencies %{
                0 => ~w(BIF CLP DJF GNF ISK JPY KMF KRW PYG RWF UGX UYI VND VUV XAF XOF XPF),
                2 =>
                  ~w(AED AFN ALL AMD AOA ARS AUD AWG AZN BAM BBD BDT BMD BND BOB BRL BSD BTN BWP
                        BYN BZD CAD CDF CHF CNY COP CRC CUP CVE CZK DKK DOP DZD EGP ERN ETB EUR FJD
                        FKP GBP GEL GHS GIP GMD GTQ GYD HKD HNL HTG HUF IDR ILS INR IRR JMD KES KGS
                        KHR KPW KYD KZT LAK LBP LKR LRD LSL MAD MDL MGA MKD MMK MNT MOP MRU MUR MVR
                        MWK MXN MYR MZN NAD NGN NIO NOK NPR NZD PAB PEN PGK PHP PKR PLN QAR RON RSD
                        RUB SAR SBD SCR SDG SEK SGD SHP SLE SOS SRD SSP STN SVC SYP SZL THB TJS TMT
                        TOP TRY TTD TWD TZS UAH USD UYU UZS VES WST XCD XCG YER ZAR ZMW ZWG),
                3 => ~w(BHD IQD JOD KWD LYD OMR TND)
              }
              |> Enum.flat_map(fn {decimals, codes} -> Enum.map(codes, &{&1, decimals}) end)
              |> Map.new()
  @codes @currencies |> Map.keys() |> Enum.sort()

  @doc "The currencies a User can choose from."
  def currencies, do: @codes

  @doc "How many decimals amounts in it have. A bank may send a currency that isn't in the list."
  def decimals(currency), do: Map.get(@currencies, currency, 2)

  @doc """
  What to call a currency. Points and miles may come with an address instead of a
  code, which is never fetched: its last part is the name.
  """
  def name(currency) do
    case URI.new(currency) do
      {:ok, %URI{scheme: "" <> _, host: "" <> host, path: path}} ->
        (path || "") |> String.split("/", trim: true) |> List.last(host) |> URI.decode()

      _ ->
        currency
    end
  end

  @doc "An amount as text, such as `−$1,234.50`. Never leaves out a digit."
  def format(amount, currency),
    do: write(split(amount, currency), Decimal.negative?(amount), currency)

  defp write({whole, decimals}, negative, currency),
    do: Locale.amount(whole, decimals, negative, currency, name(currency))

  @doc """
  An amount for a picture, whose text form has every digit: from 100 on, and where it has
  none, without decimals. `rounding` is one of `Decimal`'s, for what is left out.
  """
  def brief(amount, currency, rounding \\ :half_up) do
    whole = Decimal.round(amount, 0, rounding)

    if Decimal.equal?(whole, amount) or not Decimal.lt?(Decimal.abs(amount), 100) do
      write(split_at(whole, 0), Decimal.negative?(whole), currency)
    else
      amount |> Decimal.round(decimals(currency), rounding) |> format(currency)
    end
  end

  @doc "An amount without its sign, as a form shows it and `cast_amount/4` reads it."
  def plain(amount, currency) do
    {whole, decimals} = split(amount, currency)
    Locale.join(whole, decimals)
  end

  @doc "The same for a machine to read, whatever the locale."
  def exact(amount, currency) do
    case split(amount, currency) do
      {whole, ""} -> whole
      {whole, decimals} -> whole <> "." <> decimals
    end
  end

  @doc "A number that is no amount of money, such as of shares. Never leaves out a digit."
  def quantity(number) do
    {whole, decimals} = split_at(number, 0)
    if(Decimal.negative?(number), do: "−", else: "") <> Locale.digits(whole, decimals)
  end

  @doc """
  A round amount for an axis whose furthest one from zero is `most`: `$2,000`, or
  `$20K` on one that reaches 10,000.
  """
  def short(amount, currency, most) do
    # A zero may have an exponent, which would be written out.
    amount = if Decimal.equal?(amount, 0), do: Decimal.new(0), else: amount
    size = Decimal.abs(amount)

    {unit, unit_name} =
      if Decimal.lt?(Decimal.abs(most), 10_000),
        do: {1, ""},
        else:
          Enum.find(
            [
              {1_000_000_000_000, pgettext("trillion", "T")},
              {1_000_000_000, pgettext("billion", "B")},
              {1_000_000, pgettext("million", "M")},
              {1000, pgettext("thousand", "K")}
            ],
            {1, ""},
            fn {unit, _} -> not Decimal.lt?(size, unit) end
          )

    {whole, decimals} = size |> Decimal.div(unit) |> split_at(0)
    Locale.amount(whole, decimals, Decimal.negative?(amount), currency, name(currency), unit_name)
  end

  defp split(amount, currency), do: split_at(amount, decimals(currency))

  defp split_at(amount, least) do
    [whole | decimals] =
      amount |> Decimal.abs() |> Decimal.to_string(:normal) |> String.split(".")

    decimals = decimals |> Enum.join() |> String.trim_trailing("0")
    {whole, String.pad_trailing(decimals, least, "0")}
  end

  @doc "Runs a function that adds up `Decimal`s without rounding any digit away, as SQL does."
  def every_digit(fun), do: Decimal.Context.with(%Decimal.Context{precision: 100}, fun)

  @doc """
  Reads the text a User typed in the field `from` into the amount `to`.
  `:negative` allows amounts below zero, and `zero: false` refuses zero.
  """
  def cast_amount(changeset, from, to, currency, opts \\ []) do
    with text when is_binary(text) <- get_field(changeset, from),
         {:ok, amount} <- parse(text, currency, opts[:negative] || false),
         {:ok, amount} <- zero(amount, opts[:zero]) do
      put_change(changeset, to, amount)
    else
      nil -> changeset
      {:error, message} -> add_error(changeset, from, message)
    end
  end

  defp zero(amount, allowed) do
    if allowed == false and Decimal.equal?(amount, 0),
      do: {:error, above_zero()},
      else: {:ok, amount}
  end

  @doc "Reads one amount that a User typed, or nil if there is none."
  @spec read(term, String.t()) :: {:ok, Decimal.t() | nil} | {:error, String.t()}
  def read(text, currency) when is_binary(text) do
    if String.trim(text) == "", do: {:ok, nil}, else: parse(text, currency, false)
  end

  def read(nil, _), do: {:ok, nil}
  # No form sends anything else.
  def read(_, currency), do: parse("", currency, false)

  defp parse(text, currency, negative) do
    case Locale.parse(text) do
      {sign, whole, decimals} when sign == "" or negative ->
        if String.length(decimals) <= decimals(currency),
          do: {:ok, Decimal.new(sign <> "0" <> whole <> "." <> decimals <> "0")},
          else: {:error, too_many_decimals(currency, decimals(currency))}

      _ ->
        {:error, gettext("Write an amount like %{example}", example: example(currency))}
    end
  end

  @doc "What to say of an amount that is zero, where that makes no sense."
  def above_zero, do: gettext("Write an amount above zero")

  defp example(currency) do
    amount = if decimals(currency) == 0, do: "1234", else: "1234.5"
    plain(Decimal.new(amount), currency)
  end

  defp too_many_decimals(currency, 0),
    do: gettext("%{currency} has no decimals", currency: currency)

  defp too_many_decimals(currency, most),
    do: gettext("%{currency} has at most %{most} decimals", currency: currency, most: most)
end
