defmodule Spending.Receipts do
  @moduledoc """
  The receipts of Transactions (`Spending.Receipt`): adding, removing and finding them,
  and their files, in the App's file storage. Who may do what is up to `Spending.Access`.

  A file and its row can't be written at one moment, so the table `unused_files` has every
  file that may be there without a receipt:

    * An id is put there before its file is written, and taken out in the database
      transaction that adds the receipt. Whatever stops that halfway leaves it there.
    * A trigger puts it back when the receipt's row goes, however that happens: with its
      Transaction, its Account or its User. If that is rolled back, so is this.

  `clean_up/0` deletes those files. **To erase anyone's receipts, delete the rows, commit,
  and call it: `:ok` means that no file of a deleted receipt is left.** It also runs at the
  start and every hour (`Spending.Receipts.Schedule`), for what was left by a stop or a
  failure.
  """
  import Ecto.Query
  require Logger

  alias Spending.{Access, Account, Clock, Edits, Instance, LastChange, Receipt, Repo, Transaction}

  @max_bytes 10_000_000

  @doc "The most that one may have."
  def max_bytes, do: @max_bytes

  @doc "Those of a Transaction that the User can see, in the order they were added."
  @spec list(Spending.User.t(), String.t()) :: [Receipt.t()]
  def list(user, transaction_id) do
    from(r in Access.receipts(user),
      where: r.transaction_id == ^transaction_id,
      order_by: [r.inserted_at, r.id]
    )
    |> Repo.all()
  end

  @doc "The path of its file."
  def path(%Receipt{id: id}), do: file(id)

  defp file(id), do: Path.join(Instance.current().config.receipts_path, id)

  @doc """
  Adds a copy of the file at `path` to the User's Transaction, whatever it is called. The
  error is `:type` for what is no JPEG, PNG, WebP or PDF by what is in it, `:size` for one
  that is too big, or `:storage` if it can't be kept now.
  """
  @spec add(Spending.User.t(), String.t(), Path.t()) ::
          {:ok, String.t()} | {:error, :type | :size | :storage}
  def add(user, transaction_id, path) do
    with {:ok, %{size: size}} when size <= @max_bytes <- File.stat(path),
         {:ok, content} <- File.read(path),
         type when type != nil <- type(content) do
      add_content(user, transaction_id, type, content)
    else
      {:ok, _too_big} -> {:error, :size}
      nil -> {:error, :type}
      {:error, reason} -> not_kept(reason)
    end
  end

  defp type(<<0xFF, 0xD8, 0xFF, _::binary>>), do: :jpeg
  defp type(<<0x89, "PNG\r\n", 0x1A, "\n", _::binary>>), do: :png
  defp type(<<"RIFF", _::32, "WEBP", _::binary>>), do: :webp
  defp type(<<"%PDF-", _::binary>>), do: :pdf
  defp type(_), do: nil

  defp add_content(user, transaction_id, type, content) do
    id = Ecto.UUID.generate()
    Repo.query!("INSERT INTO unused_files (id) VALUES ($1)", [Ecto.UUID.dump!(id)])

    try do
      Edits.record(user, [transaction_id], fn [transaction] ->
        # Until this is committed or undone, `clean_up/0` waits for it.
        if use_file(id) do
          with :ok <- write(file(id), content) do
            Repo.insert!(%Receipt{
              id: id,
              transaction_id: transaction.id,
              type: type,
              size: byte_size(content),
              inserted_at: Clock.now()
            })

            {:ok, id}
          end
        else
          {:error, :cleaned_up}
        end
      end)
    rescue
      error ->
        clean_up()
        reraise error, __STACKTRACE__
    end
    |> case do
      {:ok, id} -> {:ok, id}
      # Between the two above. Nothing was written yet.
      {:error, :cleaned_up} -> add_content(user, transaction_id, type, content)
      {:error, reason} -> not_kept(reason)
    end
  end

  defp use_file(id),
    do:
      match?(
        {1, _},
        Repo.delete_all(from f in "unused_files", where: f.id == type(^id, :binary_id))
      )

  defp not_kept(reason) do
    Logger.error("a receipt couldn't be kept: #{inspect(reason)}")
    {:error, :storage}
  end

  # It is on the disk before the row says that it is there.
  defp write(path, content) do
    with :ok <- File.mkdir_p(Path.dirname(path)),
         {:ok, file} <- :file.open(path, [:write, :exclusive, :raw, :binary]) do
      written = with :ok <- :file.write(file, content), do: :file.sync(file)
      closed = :file.close(file)
      with :ok <- written, do: closed
    end
  end

  @doc "Takes one away from its Transaction, which can be undone."
  @spec remove(Spending.User.t(), String.t()) :: {:ok, String.t()}
  def remove(user, id) do
    receipt = Access.receipt!(user, id)

    Edits.record(user, [receipt.transaction_id], fn [transaction] ->
      from(r in Receipt, where: r.id == ^receipt.id and r.transaction_id == ^transaction.id)
      |> Repo.update_all(set: [removed: true])

      {:ok, receipt.id}
    end)
  end

  @doc """
  Deletes every file that no receipt has. `:error` if one is left, which is tried again
  later. It waits for those that are just being added.
  """
  @spec clean_up() :: :ok | :error
  def clean_up do
    if Repo.exists?(from f in "unused_files", select: f.id), do: delete_unused(), else: :ok
  end

  defp delete_unused do
    {:ok, left} =
      Repo.transact(fn ->
        ids =
          Repo.all(
            from f in "unused_files",
              select: type(f.id, :binary_id),
              order_by: f.id,
              lock: "FOR UPDATE"
          )

        results = Enum.group_by(ids, &delete_file/1)
        deleted = results[:ok] || []

        Repo.delete_all(
          from f in "unused_files", where: f.id in type(^deleted, {:array, :binary_id})
        )

        {:ok, Map.delete(results, :ok)}
      end)

    if left == %{} do
      :ok
    else
      Logger.error("files of deleted receipts are left: #{inspect(Map.keys(left))}")
      :error
    end
  end

  defp delete_file(id) do
    case File.rm(file(id)) do
      {:error, :enoent} -> :ok
      {:error, reason} -> reason
      :ok -> :ok
    end
  end

  # When two Transactions become one

  @doc "The one goes, so its receipts go to the other."
  def move(from, to), do: Repo.update_all(kept(from), set: [transaction_id: to])

  @doc "As `move/2`, until `move_back/2`, as the User may take back that the two are one."
  def lend(from, to),
    do: Repo.update_all(kept(from), set: [transaction_id: to, merged_from_id: from])

  @doc "Undoes `lend/2`."
  def move_back(from, to) do
    from(r in Receipt, where: r.transaction_id == ^to and r.merged_from_id == ^from)
    |> Repo.update_all(set: [transaction_id: from, merged_from_id: nil])
  end

  defp kept(id), do: from(r in Receipt, where: r.transaction_id == ^id and not r.removed)

  # Undoing, for `Spending.Edits`

  @doc "The ids of those that each of these Transactions has, by its id."
  def kept_by(transaction_ids) do
    from(r in Receipt,
      where: r.transaction_id in ^transaction_ids and not r.removed,
      order_by: r.id,
      select: {r.transaction_id, r.id}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  @doc "What to give `restore/1` to go from `now` back to `before`. Others that come meanwhile stay."
  def difference(before, now), do: %{added: now -- before, removed: before -- now}

  def restore(%{"added" => added, "removed" => removed}) do
    # One lent goes back by `move_back/2`.
    Repo.update_all(from(r in Receipt, where: r.id in ^added and is_nil(r.merged_from_id)),
      set: [removed: true]
    )

    Repo.update_all(from(r in Receipt, where: r.id in ^removed), set: [removed: false])
  end

  # Kept by a version without receipts.
  def restore(nil), do: :ok

  @doc "Deletes the User's removed ones that undoing their last change can't bring back."
  def forget_removed(user) do
    theirs =
      from t in Transaction,
        join: a in Account,
        on: a.id == t.account_id,
        where: a.user_id == ^user.id,
        select: t.id

    can_undo =
      from l in LastChange,
        where: l.transaction_id == parent_as(:receipt).transaction_id,
        where:
          fragment(
            "? #> '{receipts,removed}' @> to_jsonb(?::text)",
            l.before,
            parent_as(:receipt).id
          )

    Repo.delete_all(
      from r in Receipt,
        as: :receipt,
        where: r.removed and r.transaction_id in subquery(theirs) and not exists(can_undo)
    )
  end
end
