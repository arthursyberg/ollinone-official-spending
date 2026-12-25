defmodule Spending.Transaction do
  @moduledoc """
  One movement of money: `amount` is above zero for a Credit and below for a
  Debit. `date` is a plain date, without a time zone.

  These fields are what the Account's source says: for a Manual Account, what
  its User typed. What a User changes about a bank's Transaction must be stored
  apart from them, so that a sync can't overwrite it.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Account, Money}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "transactions" do
    field :date, :date
    field :amount, :decimal
    field :description, :string
    # From SimpleFIN: its id within the Account, and the times the bank sent
    field :source_id, :string
    field :pending, :boolean, default: false
    field :posted_at, :utc_datetime_usec
    field :transacted_at, :utc_datetime_usec
    # The amount as a form has it
    field :direction, Ecto.Enum, values: [:debit, :credit], virtual: true, default: :debit
    field :amount_text, :string, virtual: true
    field :inserted_at, :utc_datetime_usec
    belongs_to :account, Account
  end

  @doc "What a User types for one in a Manual Account, whose `account` is loaded."
  def manual_changeset(transaction, params) do
    required = [:description, :amount_text, :direction, :date]

    transaction
    |> fill_form_fields()
    |> cast(params, required)
    |> validate_required(required, message: gettext("Fill this in"))
    |> validate_length(:description, max: 200, message: gettext("This is too long"))
    |> validate_change(:date, fn :date, date ->
      if date.year in 1900..2999, do: [], else: [date: gettext("Check the year")]
    end)
    |> Money.cast_amount(:amount_text, :amount, transaction.account.currency)
    |> put_sign()
  end

  defp fill_form_fields(%{amount: nil} = transaction), do: transaction

  defp fill_form_fields(%{amount: amount} = transaction) do
    %{
      transaction
      | direction: if(Decimal.negative?(amount), do: :debit, else: :credit),
        amount_text: Money.plain(amount, transaction.account.currency)
    }
  end

  defp put_sign(changeset) do
    amount = get_field(changeset, :amount)

    cond do
      changeset.errors[:amount_text] || !amount ->
        changeset

      Decimal.equal?(amount, 0) ->
        add_error(changeset, :amount_text, gettext("Write an amount above zero"))

      get_field(changeset, :direction) == :debit ->
        put_change(changeset, :amount, amount |> Decimal.abs() |> Decimal.negate())

      true ->
        put_change(changeset, :amount, Decimal.abs(amount))
    end
  end
end
