defmodule SpendingWeb.CSV do
  @moduledoc """
  Rows as CSV, for a spreadsheet to open. Banks and shops decide what most texts in it
  say, so none may become a formula there: one that looks like it gets a `'` in front.
  Amounts are numbers of ours, written without a currency or commas.
  """

  alias Spending.Money

  # Spreadsheets in countries that write 1,50 split at semicolons instead of commas,
  # quotes or not, so a cell may also begin after one of those.
  @formula ~r/(^|;)([\s\p{Cf}]*)(?=[=+\-@＝＋－＠])/u

  @doc "What a file begins with, so that Excel reads it as UTF-8."
  def start, do: "\uFEFF"

  @doc "An amount comes with its currency, for how many decimals it has."
  @spec row([String.t() | {Decimal.t(), String.t()} | Date.t() | nil]) :: iodata
  def row(cells), do: [cells |> Enum.map(&cell/1) |> Enum.intersperse(","), "\r\n"]

  defp cell(nil), do: ""

  defp cell({amount, currency}),
    do: [if(Decimal.negative?(amount), do: "-", else: ""), Money.plain(amount, currency)]

  defp cell(%Date{} = date), do: Date.to_iso8601(date)

  defp cell(text) do
    text =
      text
      |> String.replace(~r/[\p{Cc}\x{2028}\x{2029}]+/u, " ")
      |> String.replace(@formula, "\\1\\2'")
      |> String.replace("\"", "\"\"")

    [?", text, ?"]
  end
end
