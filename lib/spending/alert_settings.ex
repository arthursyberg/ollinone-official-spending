defmodule Spending.AlertSettings do
  @moduledoc """
  Which Alerts a User gets and from when on. Broken connections aren't among them, as
  nobody can turn those off.

  `off` is stored rather than what is on, so that a new kind starts turned on.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Alert, Money}

  @type t :: %__MODULE__{}

  @kinds Alert.kinds() -- [:connection]

  @primary_key {:user_id, :binary_id, autogenerate: false}
  schema "alert_settings" do
    field :off, {:array, Ecto.Enum}, values: @kinds, default: []
    field :budget_percent, :integer, default: 90
    field :bill_days, :integer, default: 3
    # What was chosen, by kind and currency: `amount/3` has the defaults
    field :limits, :map, virtual: true, default: %{}
    # As a form has them. `amounts` has a text for each currency's name, by kind.
    field :on, {:array, :string}, virtual: true
    field :amounts, :map, virtual: true, default: %{}
  end

  def kinds, do: @kinds

  @doc "The amount for `:large` or `:low` in a currency, or nil for no Alert."
  @spec amount(t, :large | :low, String.t()) :: Decimal.t() | nil
  def amount(settings, kind, currency),
    do: Map.get_lazy(settings.limits, {kind, currency}, fn -> default(kind, currency) end)

  # About the same worth everywhere. What points are worth can't be known.
  defp default(kind, currency) do
    if currency in Money.currencies() do
      usual = if kind == :large, do: 500, else: 100
      Decimal.new(if Money.decimals(currency) == 0, do: usual * 100, else: usual)
    end
  end

  @doc "As a form shows them, with the amounts in those currencies."
  def shown(settings, currencies) do
    amounts =
      for kind <- [:large, :low], into: %{} do
        {"#{kind}",
         for(
           currency <- currencies,
           amount = amount(settings, kind, currency),
           into: %{},
           do: {currency, Money.plain(amount, currency)}
         )}
      end

    %{settings | on: Enum.map(@kinds -- settings.off, &"#{&1}"), amounts: amounts}
  end

  @doc """
  What a User typed. What is wrong with one of the `amounts` is in an error on that field
  with its `kind` and `currency`. An empty one is for no Alert.
  """
  def changeset(settings, params, currencies) do
    number = gettext("Write a whole number")

    changeset =
      settings
      |> cast(params, [:on, :budget_percent, :bill_days, :amounts],
        # Else an empty one would be the default.
        empty_values: [],
        message: fn _, _ -> number end
      )
      |> validate_required([:budget_percent, :bill_days], message: number)
      |> validate_inclusion(:budget_percent, 1..100, message: gettext("Write 1 to 100"))
      |> validate_inclusion(:bill_days, 1..30, message: gettext("Write 1 to 30"))

    on = get_field(changeset, :on) || []
    changeset = put_change(changeset, :off, Enum.reject(@kinds, &("#{&1}" in on)))
    texts = get_field(changeset, :amounts)

    for kind <- [:large, :low], currency <- currencies, reduce: changeset do
      changeset ->
        case read(texts["#{kind}"][currency], currency) do
          {:ok, amount} ->
            limits = changeset |> get_field(:limits) |> Map.put({kind, currency}, amount)
            put_change(changeset, :limits, limits)

          {:error, message} ->
            add_error(changeset, :amounts, message, kind: kind, currency: currency)
        end
    end
  end

  defp read(text, currency) do
    changeset =
      {%{}, %{text: :string, amount: :decimal}}
      |> cast(%{text: text}, [:text])
      |> Money.cast_amount(:text, :amount, currency)

    case changeset.errors do
      [] -> {:ok, get_field(changeset, :amount)}
      [{_, {message, _}} | _] -> {:error, message}
    end
  end
end
