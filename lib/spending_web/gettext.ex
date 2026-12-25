defmodule SpendingWeb.Gettext.Numbers do
  @moduledoc "Fills values into texts as Gettext does, with whole numbers as the User writes them."
  @behaviour Gettext.Interpolation
  alias Gettext.Interpolation.Default

  @impl true
  def runtime_interpolate(message, bindings) do
    written =
      Map.new(bindings, fn
        {name, value} when is_integer(value) -> {name, Spending.Locale.integer(value)}
        other -> other
      end)

    Default.runtime_interpolate(message, written)
  end

  @impl true
  defmacro compile_interpolate(_type, message, bindings),
    do: quote(do: unquote(__MODULE__).runtime_interpolate(unquote(message), unquote(bindings)))

  @impl true
  def message_format, do: Default.message_format()
end

defmodule SpendingWeb.Gettext do
  @moduledoc """
  Every text a User reads goes through `gettext/1` and friends. English only for now. Whole
  numbers in one are written as `Spending.Locale` says, so give a year as text.
  """
  use Gettext.Backend, otp_app: :spending, interpolation: SpendingWeb.Gettext.Numbers

  # Tests mark every text that came through here, to find those that didn't.
  if Application.compile_env(:spending, :mark_texts, false) do
    @impl true
    def handle_missing_translation(locale, domain, context, id, bindings) do
      _ = {locale, domain, context}
      id |> SpendingWeb.Gettext.Numbers.runtime_interpolate(bindings) |> mark()
    end

    @impl true
    def handle_missing_plural_translation(_, _, _, id, plural, n, bindings) do
      if(n == 1, do: id, else: plural)
      |> SpendingWeb.Gettext.Numbers.runtime_interpolate(Map.put(bindings, :count, n))
      |> mark()
    end

    defp mark({:ok, text}) do
      {:default, if(Spending.Locale.current() == "en-XA", do: "⟦" <> text <> "⟧", else: text)}
    end

    defp mark(missing_bindings), do: missing_bindings
  end
end
