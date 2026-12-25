defmodule Spending.TimeZone do
  @moduledoc """
  Each User's time zone, in which "today" and the days of their Transactions are
  worked out. A new User starts in the Admin's `DEFAULT_TIMEZONE`. The zones are
  those of the `tz` package, which is never updated over the network.
  """
  import Ecto.Query
  alias Spending.{Account, Clock, Instance, Repo, Transaction, Updates, User}

  names =
    for file <- Path.wildcard(Path.join(:code.priv_dir(:tz), "tzdata*/*")),
        Path.extname(file) == "",
        line <- file |> File.read!() |> String.split("\n"),
        name =
          (case String.split(line) do
             ["Zone", name | _] -> name
             ["Link", _, name | _] -> name
             _ -> nil
           end),
        do: name

  @by_lowercase Map.new(names, &{String.downcase(&1), &1})
  @areas ~w(Africa America Antarctica Asia Atlantic Australia Europe Indian Pacific)
  @choices ["UTC" | Enum.sort(Enum.filter(names, &(hd(String.split(&1, "/")) in @areas)))]

  @doc "The zones to choose from: one of each place, and UTC."
  def choices, do: @choices

  @doc "The zone a new User starts in: UTC if the Admin's isn't one."
  def default, do: find(Instance.current().config.default_time_zone) || "UTC"

  @doc "The User's zone."
  def of(%User{time_zone: zone}), do: zone || default()

  @doc "The date where the User is."
  def today(user), do: DateTime.to_date(local(Clock.now(), user))

  @doc "A time as the User's clocks show it."
  def local(time, %User{} = user), do: local(time, of(user))
  def local(time, zone), do: DateTime.shift_zone!(time, zone)

  @doc """
  The day of a Transaction from a bank: when it was made, or else posted, or else
  first seen here. Banks that know only the date send midnight or noon in UTC, so
  such a time is that date in every zone.
  """
  def day(%{transacted_at: nil, posted_at: nil, inserted_at: seen}, zone),
    do: seen |> local(zone) |> DateTime.to_date()

  def day(%{transacted_at: transacted_at, posted_at: posted_at}, zone) do
    time = transacted_at || posted_at

    if DateTime.to_time(DateTime.truncate(time, :second)) in [~T[00:00:00], ~T[12:00:00]],
      do: DateTime.to_date(time),
      else: time |> local(zone) |> DateTime.to_date()
  end

  @doc "Moves the User to another zone, and the days of their Transactions from banks with them."
  @spec change(User.t(), String.t()) :: {:ok, User.t()} | :error
  def change(user, name) do
    if zone = find(name) do
      Repo.transaction(fn ->
        # First, so that a sync at the same time waits or is seen (`lock/1`).
        user = user |> Ecto.Changeset.change(time_zone: zone) |> Repo.update!(force: true)
        move_days(user, zone)
        user
      end)
      |> tap(fn _ -> Updates.changed(user.id) end)
    else
      :error
    end
  end

  @doc "The zone of that User, which can't change before the running database transaction ends."
  def lock(user_id),
    do: of(Repo.one!(from u in User, where: u.id == ^user_id, lock: "FOR SHARE"))

  defp move_days(user, zone) do
    from(t in Transaction,
      join: a in Account,
      on: a.id == t.account_id,
      where: a.user_id == ^user.id and not is_nil(t.source_id),
      select: map(t, [:id, :date, :transacted_at, :posted_at, :inserted_at])
    )
    |> Repo.all()
    |> Enum.group_by(&day(&1, zone), &{&1.id, &1.date})
    |> Enum.each(fn {day, transactions} ->
      ids = for {id, date} <- transactions, date != day, do: id

      if ids != [],
        do: Repo.update_all(from(t in Transaction, where: t.id in ^ids), set: [date: day])
    end)
  end

  defp find(name) when is_binary(name),
    do: @by_lowercase[name |> String.trim() |> String.downcase()]

  defp find(_), do: nil
end
