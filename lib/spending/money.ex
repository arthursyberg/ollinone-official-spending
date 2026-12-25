defmodule Spending.Money do
  @moduledoc """
  Amounts are `Decimal`s, never floats, in the currency of their Account.
  Different currencies are never added up. Add up in SQL, which keeps every
  digit; `Decimal` rounds to 28.
  """
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset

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

  @symbols %{
    "USD" => "$",
    "EUR" => "€",
    "GBP" => "£",
    "JPY" => "¥",
    "INR" => "₹",
    "CAD" => "CA$",
    "AUD" => "A$",
    "NZD" => "NZ$",
    "MXN" => "MX$",
    "BRL" => "R$"
  }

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
  def format(amount, currency) do
    sign = if Decimal.negative?(amount), do: "−", else: ""
    {whole, decimals} = split(amount, currency)
    sign <> symbol(currency) <> join(thousands(whole), decimals)
  end

  @doc """
  An amount for a picture, whose text form has every digit: from 100 on, and where it has
  none, without decimals. `rounding` is one of `Decimal`'s, for what is left out.
  """
  def brief(amount, currency, rounding \\ :half_up) do
    whole = Decimal.round(amount, 0, rounding)

    if Decimal.equal?(whole, amount) or not Decimal.lt?(Decimal.abs(amount), 100) do
      sign = if Decimal.negative?(whole), do: "−", else: ""

      sign <>
        symbol(currency) <> (whole |> Decimal.abs() |> Decimal.to_string(:normal) |> thousands())
    else
      amount |> Decimal.round(decimals(currency), rounding) |> format(currency)
    end
  end

  @doc "An amount without its sign, as a form shows it and `cast_amount/4` reads it."
  def plain(amount, currency) do
    {whole, decimals} = split(amount, currency)
    join(whole, decimals)
  end

  @doc "A number that is no amount of money, such as of shares. Never leaves out a digit."
  def quantity(number) do
    {whole, decimals} = split_at(number, 0)
    if(Decimal.negative?(number), do: "−", else: "") <> join(thousands(whole), decimals)
  end

  @doc """
  A round amount for an axis whose furthest one from zero is `most`: `$2,000`, or
  `$20K` on one that reaches 10,000.
  """
  def short(amount, currency, most) do
    # A zero may have an exponent, which would be written out.
    amount = if Decimal.equal?(amount, 0), do: Decimal.new(0), else: amount
    size = Decimal.abs(amount)

    {unit, letter} =
      if Decimal.lt?(Decimal.abs(most), 10_000),
        do: {1, ""},
        else:
          Enum.find(
            [{1_000_000_000_000, "T"}, {1_000_000_000, "B"}, {1_000_000, "M"}, {1000, "K"}],
            {1, ""},
            fn {unit, _} -> not Decimal.lt?(size, unit) end
          )

    if(Decimal.negative?(amount), do: "−", else: "") <>
      symbol(currency) <> quantity(Decimal.div(size, unit)) <> letter
  end

  defp symbol(currency), do: Map.get(@symbols, currency, name(currency) <> " ")
  defp thousands(whole), do: Regex.replace(~r/\B(?=(\d{3})+$)/, whole, ",")

  defp split(amount, currency), do: split_at(amount, decimals(currency))

  defp split_at(amount, least) do
    [whole | decimals] =
      amount |> Decimal.abs() |> Decimal.to_string(:normal) |> String.split(".")

    decimals = decimals |> Enum.join() |> String.trim_trailing("0")
    {whole, String.pad_trailing(decimals, least, "0")}
  end

  defp join(whole, ""), do: whole
  defp join(whole, decimals), do: whole <> "." <> decimals

  @doc """
  Reads the text a User typed in the field `from` into the amount `to`.
  `:negative` allows amounts below zero.
  """
  def cast_amount(changeset, from, to, currency, opts \\ []) do
    with text when is_binary(text) <- get_field(changeset, from),
         {:ok, amount} <- parse(text, currency, opts[:negative] || false) do
      put_change(changeset, to, amount)
    else
      nil -> changeset
      {:error, message} -> add_error(changeset, from, message)
    end
  end

  defp parse(text, currency, negative) do
    pattern = ~r/\A([-−]?)(\d{1,12}|\d{1,3}(?:,\d{3}){1,3}|(?=\.))(?:\.(\d+))?\z/u

    case Regex.run(pattern, String.trim(text)) do
      [_, sign, whole | decimals] when sign == "" or negative ->
        decimals = Enum.join(decimals)

        if String.length(decimals) <= decimals(currency) do
          sign = if sign == "", do: "", else: "-"
          whole = String.replace(whole, ",", "")
          {:ok, Decimal.new(sign <> "0" <> whole <> "." <> decimals <> "0")}
        else
          {:error, too_many_decimals(currency, decimals(currency))}
        end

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
