defmodule Spending.Goal do
  @moduledoc """
  An amount a User wants to save, by a date if they set one, and which of their
  Accounts count toward it (`account_ids`). `Spending.Goals` lists them, with how far
  each is.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{AccountChoice, GoalAccount, Money, User}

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
    |> AccountChoice.cast_currency(params, accounts)
    |> validate_required([:name, :amount_text], message: gettext("Fill this in"))
    |> validate_length(:name, max: 100, message: gettext("This is too long"))
    |> validate_change(:date, fn :date, date ->
      cond do
        date.year > today.year + 100 -> [date: gettext("Check the year")]
        not Date.after?(date, today) -> [date: gettext("Choose a day still to come")]
        true -> []
      end
    end)
    |> then(&Money.cast_amount(&1, :amount_text, :amount, get_field(&1, :currency), zero: false))
    |> AccountChoice.keep(accounts)
  end
end
