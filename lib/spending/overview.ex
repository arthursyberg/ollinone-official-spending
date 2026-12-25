defmodule Spending.Overview do
  @moduledoc "Which sections a User has on their Overview, and in which order. Kept with the User."
  alias Spending.{Repo, User}

  @sections ~w(month categories coming_up alerts budgets net latest accounts)a
  @type section :: atom

  @doc "Every section in the User's order, with whether it is shown."
  @spec sections(User.t()) :: [{section, boolean}]
  def sections(%User{} = user) do
    chosen = for name <- user.overview_order, section = read(name), do: section

    # One that came with an update goes after the one it follows by default.
    order =
      for {section, n} <- Enum.with_index(@sections), section not in chosen, reduce: chosen do
        order ->
          before = if n > 0, do: Enum.find_index(order, &(&1 == Enum.at(@sections, n - 1)))
          List.insert_at(order, if(before, do: before + 1, else: 0), section)
      end

    for section <- order, do: {section, Atom.to_string(section) not in user.overview_hidden}
  end

  @doc "The section with that name, or nil."
  @spec read(term) :: section | nil
  def read(name), do: Enum.find(@sections, &(Atom.to_string(&1) == name))

  @doc "Puts the section at that place, counted from 0."
  @spec place!(User.t(), section, integer) :: User.t()
  def place!(user, section, to) do
    change!(user, fn user ->
      order = for {s, _} <- sections(user), s != section, do: s
      to = to |> max(0) |> min(length(order))
      [overview_order: order |> List.insert_at(to, section) |> Enum.map(&Atom.to_string/1)]
    end)
  end

  @spec show!(User.t(), section, boolean) :: User.t()
  def show!(user, section, shown) do
    name = Atom.to_string(section)

    change!(user, fn user ->
      others = List.delete(user.overview_hidden, name)
      [overview_hidden: if(shown, do: others, else: [name | others])]
    end)
  end

  @doc "As it is for a new User."
  @spec reset!(User.t()) :: User.t()
  def reset!(user), do: change!(user, fn _ -> [overview_order: [], overview_hidden: []] end)

  # From what is kept now, as another page of theirs may have changed it.
  defp change!(user, changes) do
    now = Repo.get!(User, user.id)
    now |> Ecto.Changeset.change(changes.(now)) |> Repo.update!()
  end
end
