defmodule Spending.RecurringChoice do
  @moduledoc """
  What a User said about a Recurring Transaction in an Account of theirs: that it is
  none (`dismissed`), or what it is instead. A nil field is one they said nothing about.
  `amount` is above zero, whichever way it goes, and `date` a day on which it comes.

  It is known again by the Transactions it was found from when they said so
  (`transaction_ids`), as it has no row of its own (`Spending.Recurring`).
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Account, Cadence, Money}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "recurring_choices" do
    belongs_to :account, Account
    field :dismissed, :boolean, default: false
    field :name, :string
    field :cadence, Ecto.Enum, values: Cadence.all()
    field :amount, :decimal
    field :date, :date
    field :chosen_at, :utc_datetime_usec
    field :transaction_ids, {:array, :binary_id}, virtual: true, default: []
    # As a form has it
    field :amount_text, :string, virtual: true
  end

  def corrects?(choice), do: choice.cadence != nil

  @doc "What a User typed over what is shown, which `shown` has."
  def changeset(shown, params, currency, today) do
    shown
    |> cast(params, [:name, :cadence, :amount_text, :date],
      message: fn field, _ ->
        if field == :date,
          do: gettext("Check the date"),
          else: gettext("Choose one from the list")
      end
    )
    |> validate_required([:name, :cadence, :amount_text, :date], message: gettext("Fill this in"))
    |> validate_length(:name, max: 200, message: gettext("This is too long"))
    |> validate_change(:date, fn :date, date ->
      cond do
        Date.before?(date, today) -> [date: gettext("Choose today or a day still to come")]
        Date.diff(date, today) > 800 -> [date: gettext("Check the year")]
        true -> []
      end
    end)
    |> Money.cast_amount(:amount_text, :amount, currency)
    |> check_amount()
  end

  defp check_amount(changeset) do
    amount = get_field(changeset, :amount)

    if amount && Decimal.equal?(amount, 0) && !changeset.errors[:amount_text],
      do: add_error(changeset, :amount_text, Money.above_zero()),
      else: changeset
  end
end
