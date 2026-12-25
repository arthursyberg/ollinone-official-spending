defmodule Spending.Goal do
  @moduledoc """
  An amount a User wants to save, by a date if they set one, and which of their
  Accounts count toward it (`account_ids`). `Spending.Goals` lists them, with how far
  each is.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{GoalAccount, Money, User}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "goals" do
    field :position, :integer
    field :name, :string
    field :currency, :string
    field :amount, :decimal
    field :date, :date
    field :inserted_at, :utc_datetime_usec
    # As a form has them
    field :amount_text, :string, virtual: true
    field :account_ids, {:array, :binary_id}, virtual: true, default: []
    belongs_to :user, User
    has_many :accounts, GoalAccount
  end

  @doc """
  What a User typed. `accounts` are those that may count: only the ones in its
  currency do. The currency of one that is there stays.
  """
  def changeset(goal, params, accounts, today) do
    goal
    |> cast(params, [:name, :amount_text, :date, :account_ids],
      message: fn field, _ ->
        if field == :date, do: gettext("Check the date"), else: gettext("Choose from the list")
      end
    )
    |> cast_currency(params, accounts)
    |> validate_required([:name, :amount_text], message: gettext("Fill this in"))
    |> validate_length(:name, max: 100, message: gettext("This is too long"))
    |> validate_change(:date, fn :date, date ->
      cond do
        date.year > today.year + 100 -> [date: gettext("Check the year")]
        not Date.after?(date, today) -> [date: gettext("Choose a day still to come")]
        true -> []
      end
    end)
    |> cast_amount()
    |> keep_accounts(accounts)
  end

  defp cast_currency(%{data: %{id: nil}} = changeset, params, accounts) do
    changeset
    |> cast(params, [:currency])
    |> validate_inclusion(:currency, Enum.map(accounts, & &1.currency),
      message: gettext("Choose one from the list")
    )
  end

  defp cast_currency(changeset, _, _), do: changeset

  defp cast_amount(changeset) do
    changeset =
      Money.cast_amount(changeset, :amount_text, :amount, get_field(changeset, :currency))

    amount = get_field(changeset, :amount)

    if amount && Decimal.equal?(amount, 0) && !changeset.errors[:amount_text],
      do: add_error(changeset, :amount_text, Money.above_zero()),
      else: changeset
  end

  defp keep_accounts(changeset, accounts) do
    currency = get_field(changeset, :currency)
    chosen = get_field(changeset, :account_ids) || []
    ids = for a <- accounts, a.currency == currency, a.id in chosen, do: a.id
    changeset = put_change(changeset, :account_ids, ids)

    if ids == [],
      do: add_error(changeset, :account_ids, gettext("Choose at least one Account")),
      else: changeset
  end
end
