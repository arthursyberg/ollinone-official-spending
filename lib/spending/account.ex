defmodule Spending.Account do
  @moduledoc """
  A place money sits or is owed: a SimpleFIN Account when it has a `source_id`,
  a Manual Account when it hasn't. Get one through `Spending.Access` or
  `Spending.Accounts`, which fills in `balance`.

  What the bank says and what is guessed from it (`Spending.AccountGuess`) are kept
  apart from what the User chose, so that a sync can't undo that. Show `name/1` and
  `kind/1`, never the fields. A nil choice means that they decided nothing.

  Without a `user` it is `frozen?/1`: its User was deleted, and it stays as it was then
  for those it was shared with (`Spending.UserDeletion`).
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Connection, Locale, Money, User}

  @type t :: %__MODULE__{}
  @type kind :: :checking | :savings | :card | :loan | :investment | :other

  # `:other` is only ever chosen, or a Manual Account's: cash, for one.
  @kinds [:checking, :savings, :card, :loan, :investment, :other]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "accounts" do
    field :name, :string
    field :currency, :string, default: "USD"
    # What was in it before its first Transaction, so no Credit or Debit.
    field :starting_balance, :decimal, default: Decimal.new(0)
    # As a form has it
    field :starting_balance_text, :string, virtual: true
    # Below zero is owed, whichever way the bank reports it.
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
    # That its User closed it at the bank, so SimpleFIN needn't have it any more. It is
    # no longer closed once SimpleFIN does.
    field :closed, :boolean, default: false
    # What is guessed. `sign_evidence` is above zero if the bank reports money owed
    # as below zero, below if as above, and 0 if that can't be told yet.
    field :guessed_kind, Ecto.Enum, values: @kinds
    field :kind_unsure, :boolean, default: false
    field :sign_evidence, :integer, default: 0
    # What the User chose. `chosen_owed_as` is the sign of the bank's balance when
    # money is owed.
    field :chosen_name, :string
    field :chosen_kind, Ecto.Enum, values: @kinds
    field :chosen_owed_as, Ecto.Enum, values: [:negative, :positive]
    field :group, :string
    # For a loan (`Spending.Loan`): percent a year, and what they pay each month
    field :interest_rate, :decimal
    field :monthly_payment, :decimal
    # As a form has them
    field :interest_rate_text, :string, virtual: true
    field :monthly_payment_text, :string, virtual: true
    # Ids of earlier Accounts that this one may be, coming under a new id, unless its
    # User said that it is none (`Spending.SameAccounts`)
    field :may_be, {:array, :binary_id}, default: []
    field :told_apart, :boolean, default: false
    # For whoever sees it, from `Spending.Access`: its owner's name if that isn't them,
    # and whether it is in their own totals
    field :shared_by, :string, virtual: true
    field :counted, :boolean, virtual: true, default: true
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

  @doc "Whether it stays of a Deleted User. It never updates, and nobody can change it."
  def frozen?(%__MODULE__{user_id: id}), do: id == nil

  @doc "What stands for the name of its User then."
  def deleted_user, do: gettext("Deleted User")

  def kinds, do: @kinds

  @doc "What to call it."
  def name(%__MODULE__{} = account), do: account.chosen_name || account.name

  @doc "What to call it where others are too: with its owner's name, if that is someone else."
  def label(%__MODULE__{shared_by: nil} = account), do: name(account)

  def label(%__MODULE__{user_id: nil} = account),
    do: gettext("%{account} (%{owner})", account: name(account), owner: account.shared_by)

  def label(%__MODULE__{shared_by: owner} = account),
    do: gettext("%{account} (%{owner}'s)", account: name(account), owner: owner)

  @spec kind(t) :: kind
  def kind(%__MODULE__{} = account), do: account.chosen_kind || account.guessed_kind || :other

  @doc "Whether it is a kind that money is owed on."
  def owing?(account), do: kind(account) in [:card, :loan]

  @doc """
  What the App guessed and isn't sure of, which marks the Account To Review:
  `:kind`, `:owed` for whether its balance is owed or in credit, and `:same` for
  whether it is an earlier one. That is only for its owner to know.
  """
  @spec to_review(t) :: [:kind | :owed | :same]
  def to_review(%__MODULE__{shared_by: "" <> _}), do: []

  def to_review(%__MODULE__{} = account) do
    kind = account.chosen_kind == nil and account.kind_unsure

    owed =
      not manual?(account) and owing?(account) and account.chosen_owed_as == nil and
        account.sign_evidence == 0 and Decimal.positive?(account.reported_balance)

    for {what, true} <- [same: account.may_be != [], kind: kind, owed: owed], do: what
  end

  @doc "The bank's balance, with money owed below zero."
  def bank_balance(%__MODULE__{reported_balance: reported} = account) do
    if owing?(account) and owed_as(account) == :positive,
      do: Decimal.negate(reported),
      else: reported
  end

  defp owed_as(%{chosen_owed_as: sign}) when sign != nil, do: sign
  defp owed_as(%{sign_evidence: n}) when n > 0, do: :negative
  defp owed_as(%{sign_evidence: n}) when n < 0, do: :positive
  # Few cards are paid too much, so either sign is probably owed.
  defp owed_as(account), do: sign(account.reported_balance)

  defp sign(amount), do: if(Decimal.positive?(amount), do: :positive, else: :negative)

  @doc "What `chosen_owed_as` is, if the balance the bank reports now is `owed`, or isn't."
  def owed_as(account, owed) do
    case {sign(account.reported_balance), owed} do
      {sign, true} -> sign
      {:positive, false} -> :negative
      {:negative, false} -> :positive
    end
  end

  @doc "What a User chooses for any Account."
  def choices_changeset(account, params) do
    account
    |> Map.merge(%{
      chosen_name: name(account),
      chosen_kind: kind(account),
      interest_rate_text: account.interest_rate && Money.quantity(account.interest_rate),
      monthly_payment_text:
        account.monthly_payment && Money.plain(account.monthly_payment, account.currency)
    })
    |> cast(
      params,
      [:chosen_name, :chosen_kind, :group, :interest_rate_text, :monthly_payment_text],
      message: fn _, _ -> gettext("Choose one from the list") end
    )
    |> update_change(:group, &trim/1)
    |> update_change(:chosen_name, &trim/1)
    |> validate_required([:chosen_name, :chosen_kind], message: gettext("Fill this in"))
    |> validate_length(:chosen_name, max: 100, message: gettext("This is too long"))
    |> validate_length(:group, max: 50, message: gettext("This is too long"))
    # The guess they saw and left is their choice too.
    |> force_change_kind()
    |> cast_rate()
    |> cast_payment()
  end

  defp cast_rate(changeset) do
    case get_field(changeset, :interest_rate_text) do
      nil ->
        put_change(changeset, :interest_rate, nil)

      text ->
        case text |> String.replace("%", "") |> Locale.parse() do
          {"", whole, decimals} when byte_size(whole) in 1..2 and byte_size(decimals) <= 4 ->
            put_change(changeset, :interest_rate, Decimal.new(whole <> "." <> decimals <> "0"))

          _ ->
            example = Money.quantity(Decimal.new("6.25"))
            message = gettext("Write a rate like %{example}", example: example)
            add_error(changeset, :interest_rate_text, message)
        end
    end
  end

  defp cast_payment(changeset) do
    if get_field(changeset, :monthly_payment_text) do
      currency = get_field(changeset, :currency)
      changeset = Money.cast_amount(changeset, :monthly_payment_text, :monthly_payment, currency)
      amount = get_field(changeset, :monthly_payment)

      if amount && Decimal.equal?(amount, 0) && !changeset.errors[:monthly_payment_text],
        do: add_error(changeset, :monthly_payment_text, Money.above_zero()),
        else: changeset
    else
      put_change(changeset, :monthly_payment, nil)
    end
  end

  defp trim(text), do: text && String.trim(text)

  defp force_change_kind(changeset),
    do: force_change(changeset, :chosen_kind, get_field(changeset, :chosen_kind))

  @doc "What a User types for a Manual Account."
  def manual_changeset(account, params) do
    changeset =
      account
      |> cast(params, [:name, :currency, :chosen_kind, :starting_balance_text])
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
