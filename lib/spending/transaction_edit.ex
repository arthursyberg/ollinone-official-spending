defmodule Spending.TransactionEdit do
  @moduledoc """
  What a User decided about one Transaction, apart from what its source said
  (`Spending.Transaction`), so that a sync can't undo it. There is one at most,
  from the User the Account belongs to. A nil field, or no edit at all, means
  that they decided nothing about it. No tags, as `[]`, is something decided.

  Without a Category it has the guessed one. `category_at` is when they chose it,
  as `Spending.Categorizing` learns from the latest.

  `merchant` is what they renamed it to. One in a Manual Account never has it:
  its `description` is theirs already.
  """
  use Ecto.Schema
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Changeset
  alias Spending.{Category, Clock, Transaction}

  @type t :: %__MODULE__{}

  @primary_key false
  @foreign_key_type :binary_id

  schema "transaction_edits" do
    belongs_to :transaction, Transaction, primary_key: true
    belongs_to :category, Category
    field :category_at, :utc_datetime_usec
    field :merchant, :string
    field :note, :string
    field :tags, {:array, :string}
    # As a form has them. `all` is whether the name is for all with the same one.
    field :tags_text, :string, virtual: true
    field :name, :string, virtual: true
    field :all, :boolean, virtual: true, default: false
  end

  @doc "What a User fills in for any Transaction."
  def changeset(edit, params) do
    wrong = gettext("Choose one from the list")

    %{edit | tags_text: Enum.join(edit.tags || [], ", ")}
    |> cast(params, [:category_id, :note, :tags_text], message: fn _, _ -> wrong end)
    # The cast takes any text for an id.
    |> validate_change(:category_id, fn field, id ->
      if Ecto.UUID.cast(id) == :error, do: [{field, wrong}], else: []
    end)
    |> put_category_at()
    |> validate_length(:note, max: 2000, message: too_long())
    |> validate_tags(:tags_text)
    |> put_tags()
    |> foreign_key_constraint(:category_id, message: wrong)
  end

  @doc "`changeset/2` for one from a bank, called `name` now, with its new name too."
  def bank_changeset(edit, name, params) do
    %{edit | name: name}
    |> changeset(params)
    |> cast(params, [:name, :all])
    |> validate_name(:name)
  end

  defp put_category_at(changeset) do
    case fetch_change(changeset, :category_id) do
      {:ok, id} -> put_change(changeset, :category_at, category_at(id))
      :error -> changeset
    end
  end

  @doc "The `category_at` that goes with a newly chosen Category, or with none."
  def category_at(id), do: if(id, do: Clock.now())

  defp put_tags(changeset) do
    case fetch_change(changeset, :tags_text) do
      {:ok, text} -> put_change(changeset, :tags, read_tags(text))
      :error -> changeset
    end
  end

  def validate_name(changeset, field),
    do: validate_length(changeset, field, max: 200, message: too_long())

  def validate_tags(changeset, field) do
    changeset
    |> validate_length(field, max: 500, message: too_long())
    |> validate_change(field, fn field, text ->
      if Enum.any?(read_tags(text), &(String.length(&1) > 50)),
        do: [{field, too_long()}],
        else: []
    end)
  end

  defp too_long, do: gettext("This is too long")

  @doc "The tags in a text with commas between them."
  def read_tags(text) do
    (text || "")
    |> String.split(",")
    |> Enum.map(&(&1 |> String.split() |> Enum.join(" ")))
    |> Enum.reject(&(&1 == ""))
    |> add_tags([])
  end

  @doc "Tags with others after them. Upper and lower case make no difference."
  def add_tags(more, tags), do: Enum.uniq_by(tags ++ more, &String.downcase/1)

  @doc "Tags without some."
  def remove_tags(tags, gone) do
    gone = Enum.map(gone, &String.downcase/1)
    Enum.reject(tags, &(String.downcase(&1) in gone))
  end
end
