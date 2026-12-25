defmodule Spending.Categories do
  @moduledoc "The household's one list of Categories, and what each User hides from theirs."
  use Gettext, backend: SpendingWeb.Gettext
  import Ecto.Query

  alias Spending.{
    Access,
    Budgets,
    Category,
    Edits,
    Repo,
    Rule,
    RuleSplit,
    SavedFilters,
    Split,
    SplitByRule,
    Transaction,
    TransactionEdit,
    Updates
  }

  @hidden "hidden_categories"

  @doc """
  Every Category that isn't in another, by name, with its `subcategories`.
  `hidden` says whether this User hid it; hiding one hides what is in it.
  """
  def list(user) do
    categories =
      from(c in Category,
        left_join: h in ^@hidden,
        on: h.category_id == c.id and h.user_id == type(^user.id, :binary_id),
        select_merge: %{hidden: not is_nil(h.category_id)}
      )
      |> Repo.all()
      |> Enum.sort_by(&{&1 |> Category.name() |> String.downcase(), &1.id})
      |> Enum.group_by(& &1.parent_id)

    for top <- Map.get(categories, nil, []) do
      subcategories =
        for sub <- Map.get(categories, top.id, []),
            do: %{sub | parent: top, hidden: sub.hidden or top.hidden}

      %{top | parent: nil, subcategories: subcategories}
    end
  end

  @doc """
  What a User can choose from, as `{full name, id}`: all they haven't hidden,
  and those with the ids `keep`, which are chosen now.
  """
  def choices(user, keep \\ []),
    do: for(c <- flat(user), !c.hidden or c.id in keep, do: choice(c))

  @doc "Where the Transactions of a Category can go when it is deleted: any other one."
  def other_choices(user, category),
    do: for(c <- flat(user), c.id != category.id, do: choice(c))

  @doc "What a new Category can be in."
  def parent_choices(user), do: for(c <- list(user), !c.hidden, do: choice(c))

  defp flat(user), do: Enum.flat_map(list(user), &[&1 | &1.subcategories])
  defp choice(category), do: {Category.full_name(category), category.id}

  @doc "The Category that each one is in, by the id of the one that is in it."
  def parents do
    categories = Map.new(Repo.all(Category), &{&1.id, &1})
    for {id, %{parent_id: "" <> parent}} <- categories, into: %{}, do: {id, categories[parent]}
  end

  @doc "The ids of those with that text in their full name."
  def named(text) do
    text = String.downcase(text)

    for c <- Category |> Repo.all() |> Repo.preload(:parent),
        c |> Category.full_name() |> String.downcase() |> String.contains?(text),
        do: c.id
  end

  def change(category, params \\ %{}), do: Category.changeset(category, params)

  @doc "Adds a Category for the whole household, in the one with `parent_id` if there is one."
  def create(user, params) do
    %Category{user_id: user.id}
    |> Category.changeset(params)
    |> put_parent(params["parent_id"])
    |> Repo.insert()
  end

  defp put_parent(changeset, none) when none in [nil, ""], do: changeset

  defp put_parent(changeset, id) do
    with {:ok, id} <- Ecto.UUID.cast(id),
         %{parent_id: nil} <- Repo.get(Category, id) do
      changeset
      |> Ecto.Changeset.put_change(:parent_id, id)
      |> Ecto.Changeset.foreign_key_constraint(:parent_id, message: wrong_choice())
    else
      _ -> Ecto.Changeset.add_error(changeset, :parent_id, wrong_choice())
    end
  end

  def update(user, id, params) do
    user
    |> Access.category!(id, :change)
    |> Category.changeset(params)
    |> Repo.update()
    |> tap(fn _ -> Updates.changed(:everyone) end)
  end

  @doc """
  Deletes a Category after giving its Transactions, everyone's, the one with the
  id `to`. How many there were isn't said, as others' are Private. Its
  subcategories stay, in no other one.
  """
  def delete(user, id, to) do
    category = Access.category!(user, id, :change)

    Repo.transact(fn ->
      # Nobody can start using the one, or delete the other, until this is done.
      Repo.one(from c in Category, where: c.id == ^category.id, lock: "FOR UPDATE")

      with {:ok, to} <- Ecto.UUID.cast(to),
           true <- to != category.id,
           %Category{} = other <-
             Repo.one(from c in Category, where: c.id == ^to, lock: "FOR KEY SHARE") do
        for table <- [TransactionEdit, Split, Rule, RuleSplit, SplitByRule] do
          Repo.update_all(from(x in table, where: x.category_id == ^category.id),
            set: [category_id: to]
          )
        end

        Repo.update_all(
          from(t in Transaction, where: t.guessed_category_id == ^category.id),
          set: [guessed_category_id: to]
        )

        SavedFilters.move(Category, category.id, to)
        Edits.move_category(category.id, to)
        Budgets.move_category(category.id, other)
        Repo.delete(category, allow_stale: true)
      else
        _ -> {:error, wrong_choice()}
      end
    end)
    |> tap(fn _ -> Updates.changed(:everyone) end)
  end

  @doc "None can be deleted until the running database transaction ends."
  def keep_all,
    do: Repo.all(from c in Category, select: c.id, order_by: c.id, lock: "FOR KEY SHARE")

  defp wrong_choice, do: gettext("Choose one from the list")

  @doc "Hides a ready-made Category from this User's list only."
  def hide!(user, id) do
    category = Access.category!(user, id, :see)
    if !category.key, do: raise(Access.Forbidden)

    Repo.insert_all(@hidden, [row(user, category)], on_conflict: :nothing)
    :ok
  end

  @doc "Takes back `hide!/2`."
  def show!(user, id) do
    %{user_id: user_id, category_id: id} = row(user, Access.category!(user, id, :see))
    Repo.delete_all(from h in @hidden, where: h.user_id == ^user_id and h.category_id == ^id)
    :ok
  end

  # The table has no schema, so the ids are as PostgreSQL has them.
  defp row(user, category),
    do: %{user_id: Ecto.UUID.dump!(user.id), category_id: Ecto.UUID.dump!(category.id)}
end
