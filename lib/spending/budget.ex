defmodule Spending.Budget do
  @moduledoc """
  A User's plan for what may go to each Category in a month, over the Accounts they
  choose (`account_ids`). Its `kind` is `:limits`, or `:all` for one that gives all the
  money that comes in to Categories first. `Spending.Budgets` lists them, with how far
  each is.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{BudgetAccount, BudgetLimit, BudgetShare, Money, User}

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "budgets" do
    field :name, :string
    field :currency, :string
    field :kind, Ecto.Enum, values: [:limits, :all], default: :limits
    # From when on what is left, or was too much, goes on to the next month
    field :rolls_since, :date
    field :inserted_at, :utc_datetime_usec
    # As a form has them. `amounts` has a text for each Category's id.
    field :rolls, :boolean, virtual: true, default: false
    field :account_ids, {:array, :binary_id}, virtual: true, default: []
    field :amounts, :map, virtual: true, default: %{}
    # The name of its owner, for those it is shared with
    field :shared_by, :string, virtual: true
    belongs_to :user, User
    has_many :accounts, BudgetAccount
    has_many :limits, BudgetLimit
    has_many :shares, BudgetShare
  end

  @doc """
  What a User typed. `accounts` are those it may cover: only the ones in its currency
  do. `parents` has the Category that each one is in, or nil, by its id. What is
  wrong with one of the `amounts` is in an error on that field with its `category`.
  """
  def changeset(budget, params, accounts, parents) do
    budget
    |> cast(params, [:name, :kind, :rolls, :account_ids, :amounts],
      message: fn _, _ -> gettext("Choose from the list") end
    )
    |> cast_currency(params, accounts)
    |> validate_required([:name], message: gettext("Fill this in"))
    |> validate_required([:kind], message: gettext("Choose from the list"))
    |> validate_length(:name, max: 100, message: gettext("This is too long"))
    |> keep_accounts(accounts)
    |> read_amounts(parents)
  end

  defp cast_currency(%{data: %{id: nil}} = changeset, params, accounts) do
    changeset
    |> cast(params, [:currency])
    |> validate_inclusion(:currency, Enum.map(accounts, & &1.currency),
      message: gettext("Choose one from the list")
    )
  end

  defp cast_currency(changeset, _, _), do: changeset

  defp keep_accounts(changeset, accounts) do
    currency = get_field(changeset, :currency)
    chosen = get_field(changeset, :account_ids) || []
    ids = for a <- accounts, a.currency == currency, a.id in chosen, do: a.id
    changeset = put_change(changeset, :account_ids, ids)

    if ids == [],
      do: add_error(changeset, :account_ids, gettext("Choose at least one Account")),
      else: changeset
  end

  defp read_amounts(changeset, parents) do
    texts =
      for {id, text} <- get_field(changeset, :amounts) || %{},
          is_map_key(parents, id) and is_binary(text) and String.trim(text) != "",
          into: %{},
          do: {id, text}

    changeset = put_change(changeset, :amounts, texts)

    changeset =
      if texts == %{},
        do: add_error(changeset, :amounts, gettext("Write an amount for at least one Category")),
        else: changeset

    currency = get_field(changeset, :currency)

    Enum.reduce(texts, changeset, fn {id, text}, changeset ->
      case read(text, currency) do
        {:error, message} ->
          wrong(changeset, id, message)

        {:ok, _} ->
          # Or the same purchase would count for both.
          if is_map_key(texts, parents[id]),
            do: wrong(changeset, id, gettext("The Category it is in has an amount already")),
            else: changeset
      end
    end)
  end

  defp wrong(changeset, id, message),
    do: add_error(changeset, :amounts, message, category: id)

  @doc "The amounts of a changeset without errors, by Category id."
  def limits(changeset) do
    currency = get_field(changeset, :currency)

    for {id, text} <- get_field(changeset, :amounts), into: %{} do
      {:ok, amount} = read(text, currency)
      {id, amount}
    end
  end

  defp read(text, currency) do
    changeset =
      {%{text: text}, %{text: :string, amount: :decimal}}
      |> change()
      |> Money.cast_amount(:text, :amount, currency)

    case changeset.errors do
      [] -> {:ok, get_field(changeset, :amount)}
      [{_, {message, _}}] -> {:error, message}
    end
  end
end
