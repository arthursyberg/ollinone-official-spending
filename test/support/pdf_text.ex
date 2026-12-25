defmodule Spending.PDFText do
  @moduledoc """
  The texts in a PDF, as a reader that copies them would find them: by the table in each
  font that says which letters its glyphs are. It reads the file itself, not what wrote it.
  """

  @doc "Each text on every page, in the order they are drawn, with a line for each."
  def read("%PDF-" <> _ = pdf) do
    objects =
      for [_, id, body] <- Regex.scan(~r/(?:^|\n)(\d+) 0 obj\s(.*?)\sendobj/s, pdf),
          into: %{},
          do: {id, body}

    fonts =
      for {_, body} <- objects,
          [_, name, id] <- Regex.scan(~r"/(F\d+) (\d+) 0 R", body),
          [_, table] <- [Regex.run(~r"/ToUnicode (\d+) 0 R", objects[id] || "")],
          into: %{},
          do: {name, letters(stream(objects[table]))}

    pages =
      for {_, body} <- Enum.sort_by(objects, fn {id, _} -> String.to_integer(id) end),
          content = stream(body),
          content =~ " Tf",
          do: page(content, fonts)

    pages |> List.flatten() |> Enum.join("\n")
  end

  defp stream(body) do
    with [_, data] <- Regex.run(~r/stream\r?\n(.*)\r?\nendstream/s, body) do
      if body =~ "FlateDecode", do: :zlib.uncompress(data), else: data
    else
      _ -> ""
    end
  end

  defp letters(table) do
    for [_, block] <- Regex.scan(~r/beginbfchar(.*?)endbfchar/s, table),
        [_, glyph, text] <- Regex.scan(~r/<(\w+)>\s*<(\w+)>/, block),
        into: %{},
        do: {String.upcase(glyph), text |> Base.decode16!(case: :mixed) |> utf16()}
  end

  defp utf16(bytes), do: :unicode.characters_to_binary(bytes, {:utf16, :big})

  defp page(content, fonts) do
    ~r"/(F\d+) [\d.]+ Tf|\[([^\]]*)\]\s*TJ|<([0-9A-Fa-f]+)>\s*Tj"
    |> Regex.scan(content)
    |> Enum.flat_map_reduce(nil, fn
      [_, font], _ -> {[], font}
      [_ | shown], font -> {[decode(List.last(shown), fonts[font])], font}
    end)
    |> elem(0)
  end

  defp decode(shown, letters) do
    shown =
      if shown =~ "<",
        do: Regex.scan(~r/<(\w+)>/, shown, capture: :all_but_first),
        else: [[shown]]

    for [hex] <- shown, <<glyph::binary-4 <- String.upcase(hex)>>, into: "" do
      Map.get(letters, glyph, "\uFFFD")
    end
  end
end
