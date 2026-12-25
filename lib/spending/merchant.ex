defmodule Spending.Merchant do
  @moduledoc """
  Makes a readable merchant name of a bank's text, such as "Blue Bottle" of
  "SQ *BLUE BOTTLE #123 SEATTLE WA". What it isn't sure to be noise stays. The
  bank's own text is always kept beside it.
  """

  # What banks and card processors put in front of a name.
  @prefix ~r/\A(
      (pos|debit|credit)?\s*(card\s+)?purchase(\s+authorized)?(\s+on)?(?=\s)
    | (pos|checkcard|debit\s+card|recurring\s+payment|ach\s+debit|ach\s+credit)(\s+(debit|purchase))?(?=\s)
    | (sq|tst|sp|pp|paypal|py|ic|dd|zsk)\s?\*
    | \d{1,2}\/\d{1,2}(\/\d{2,4})?(?=\s)
    | [\s\-:]+
  )/ixu

  # A shop's or card's number, a reference or a phone number, with the place after it.
  @number ~r/(?<=\S)(\s+|\*)(\#\s?\d+|\d{3,}|[x*]{2,}\d+|\d{3}-\d{3}-\d{4}|\d{1,2}\/\d{1,2}(\/\d{2,4})?|(?=\w*\d\w*\d)(?=\w*[A-Z])[A-Z0-9]{8,})(?=\s|\z).*\z/su

  @small ~w(of the and at for in on to)
  # Said letter by letter, though they have a vowel in them.
  @letters ~w(ATM USA IBM UPS USPS AMC AT&T IKEA)

  @spec name(String.t()) :: String.t()
  def name(text) do
    name = text |> strip_prefixes() |> strip_number() |> String.trim()
    if name =~ ~r/\p{L}{2}/u, do: capitalize(name), else: text
  end

  defp strip_prefixes(text) do
    case Regex.replace(@prefix, text, "") do
      ^text -> text
      rest -> strip_prefixes(rest)
    end
  end

  # A check is known by its number.
  defp strip_number(text) do
    stripped = if text =~ ~r/\Ache(ck|que)\b/i, do: text, else: Regex.replace(@number, text, "")
    if stripped =~ ~r/\p{L}{2}/u, do: stripped, else: text
  end

  # Only for one all in capitals. Any other was written with care.
  defp capitalize(name) do
    if name =~ ~r/\p{Ll}/u do
      name
    else
      ~r/[\p{L}\p{N}&'’.]+/u
      |> Regex.replace(name, &word/1)
      |> then(&Regex.replace(~r/\A\p{Ll}/u, &1, fn letter -> String.upcase(letter) end))
    end
  end

  defp word(word) do
    cond do
      word in @letters or not (word =~ ~r/[AEIOUY\d]|[^\x00-\x7F]/u) -> word
      String.downcase(word) in @small -> String.downcase(word)
      word =~ ~r/\AMC\p{L}{3}/u -> "Mc" <> String.capitalize(String.slice(word, 2..-1//1))
      true -> String.capitalize(word)
    end
  end
end
