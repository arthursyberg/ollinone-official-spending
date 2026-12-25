defmodule Spending.Account do
  @moduledoc """
  A place money sits or is owed: a SimpleFIN Account when it has a `source_id`,
  a Manual Account when it hasn't. Get one through `Spending.Access` or
  `Spending.Accounts`, which fills in `balance`.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Connection, Money, User}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "accounts" do
    field :name, :string
    field :currency, :string, default: "USD"
    # What was in it before its first Transaction, so no Credit or Debit.
    field :starting_balance, :decimal, default: Decimal.new(0)
    # As a form has it
    field :starting_balance_text, :string, virtual: true
    field :balance, :decimal, virtual: true
    # For a SimpleFIN Account: SimpleFIN's id for it, its bank, and the balance
    # the bank reported and when. A currency may then be an address, never fetched.
    field :source_id, :string
    field :institution, :string
    field :reported_balance, :decimal
    field :balance_at, :utc_datetime_usec
    # SimpleFIN's id for its bank's link, which errors name
    field :source_connection_id, :string
    # When a sync last brought all there was, and up to when its history is in
    field :synced_at, :utc_datetime_usec
    field :complete_until, :utc_datetime_usec
    field :inserted_at, :utc_datetime_usec
    belongs_to :user, User
    belongs_to :simplefin_connection, Connection

    # Stretches of time SimpleFIN couldn't fill any more
    embeds_many :gaps, Gap, primary_key: false, on_replace: :delete do
      field :from, :utc_datetime_usec
      field :to, :utc_datetime_usec
    end
  end

  @doc "Whether its User keeps it by hand."
  def manual?(%__MODULE__{source_id: id}), do: id == nil

  @doc "What a User types for a Manual Account."
  def manual_changeset(account, params) do
    changeset =
      account
      |> cast(params, [:name, :currency, :starting_balance_text])
      |> validate_required([:name, :currency], message: gettext("Fill this in"))
      |> validate_length(:name, max: 100, message: gettext("This is too long"))
      |> validate_inclusion(:currency, Money.currencies(),
        message: gettext("Choose one from the list")
      )

    Money.cast_amount(
      changeset,
      :starting_balance_text,
      :starting_balance,
      get_field(changeset, :currency),
      negative: true
    )
  end
end
