defmodule Spending.PolishTest do
  @moduledoc "Every text, date and amount is written for the User (`SpendingWeb.PolishCase`)."
  use SpendingWeb.PolishCase

  test("every screen of one who just came", ctx, do: walk(ctx, :empty))
  test("every screen with some of everything", ctx, do: walk(ctx, :small))

  # The walk can't come by every state of a page, such as a rare error. This reads the code.
  test "no template has a text of its own" do
    templates =
      for path <- Path.wildcard("lib/**/*.{ex,heex}"),
          code = File.read!(path),
          template <- if(path =~ ".heex", do: [code], else: sigils(code)),
          do: {path, template}

    assert length(templates) > 100

    wrong =
      for {path, template} <- templates,
          text <- own_texts(template),
          text =~ ~r/\p{L}/u,
          uniq: true,
          do: "#{path}: #{inspect(text)}"

    assert wrong == [], Enum.join(wrong, "\n")
  end

  test "only Spending.Locale writes dates" do
    for path <- Path.wildcard("lib/**/*.ex"), path != "lib/spending/locale.ex" do
      refute File.read!(path) =~ "strftime", path
    end
  end

  defp sigils(code) do
    for [_, long, short] <-
          Regex.scan(~r/~H(?:"""\n(.*?)\n *"""|\|(.*?)\|)/s, code <> "|", capture: :all)
          |> Enum.map(&pad/1),
        do: long <> short
  end

  defp pad([all, long]), do: [all, long, ""]
  defp pad(three), do: three

  # Without scripts, comments and what is Elixir
  defp own_texts(template) do
    html =
      template
      |> String.replace(~r/<script.*?<\/script>|<style.*?<\/style>|<!--.*?-->|<%.*?%>/s, "")
      |> without_code("", 0)

    read = Enum.join(read(), "|")
    fields = for [_, text] <- Regex.scan(~r/\s(?:#{read})="([^"]*)"/, html), do: text

    fields ++
      (html
       |> String.replace(~r/<[^>]*>/s, "\n")
       |> String.split("\n")
       |> Enum.map(&String.trim/1))
  end

  defp without_code("", kept, _), do: kept
  defp without_code("{" <> rest, kept, deep), do: without_code(rest, kept, deep + 1)
  defp without_code("}" <> rest, kept, deep), do: without_code(rest, kept, deep - 1)

  defp without_code(<<char::utf8, rest::binary>>, kept, deep),
    do: without_code(rest, if(deep == 0, do: <<kept::binary, char::utf8>>, else: kept), deep)
end
