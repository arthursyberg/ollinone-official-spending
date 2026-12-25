defmodule Spending.OneOff do
  @moduledoc "A cost, or money coming in, that a User tries in the forecast. It has no table, so it can't be stored."
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{ForecastPlan, Money}

  @type t :: %__MODULE__{}

  @primary_key false
  embedded_schema do
    field :way, Ecto.Enum, values: [:cost, :credit], default: :cost
    field :amount_text, :string
    field :amount, :decimal
    field :date, :date
    field :account_id, :binary_id
  end

  @fields [:way, :amount_text, :date, :account_id]

  @doc "What a User typed, for one of the Accounts of `forecasts`."
  def changeset(one_off, params, forecasts) do
    changeset =
      one_off
      |> cast(params, @fields,
        message: fn field, _ ->
          if field == :date, do: gettext("Check the date"), else: gettext("Choose from the list")
        end
      )
      |> validate_required(@fields, message: gettext("Fill this in"))

    case Enum.find(forecasts, &(&1.account.id == get_field(changeset, :account_id))) do
      nil ->
        validate_change(changeset, :account_id, fn _, _ ->
          [account_id: gettext("Choose one from the list")]
        end)

      %{account: account, today: today} ->
        changeset
        |> validate_change(:date, fn _, date ->
          if Date.after?(date, today) and not Date.after?(date, ForecastPlan.last(today)),
            do: [],
            else: [date: gettext("Choose a day in the next 12 months")]
        end)
        |> Money.cast_amount(:amount_text, :amount, account.currency)
        |> above_zero()
    end
  end

  defp above_zero(changeset) do
    amount = get_field(changeset, :amount)

    if amount && Decimal.equal?(amount, 0),
      do: add_error(changeset, :amount_text, Money.above_zero()),
      else: changeset
  end

  @doc "Its amount, below zero for a cost."
  def signed(%__MODULE__{way: :cost, amount: amount}), do: Decimal.negate(amount)
  def signed(%__MODULE__{amount: amount}), do: amount
end
