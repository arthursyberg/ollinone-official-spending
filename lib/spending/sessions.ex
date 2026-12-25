defmodule Spending.Sessions do
  @moduledoc """
  Who a browser belongs to, tied to that User's tokens at the Hub.

  The browser holds an opaque token, of which only a hash is stored. Once the
  Hub's access token has run out (15 minutes), the session is renewed before it
  is used again. The Hub's refresh tokens work once, so a row lock lets one
  renewal per session run at a time. `invalid_grant` ends the session: that is
  how a Restricted or deleted User is shut out. Any other failure keeps it for
  the next try.
  """
  use Ecto.Schema
  import Ecto.Query
  alias Spending.{Clock, Hub, Repo, TimeZone, User}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id

  schema "sessions" do
    field :token_hash, :binary, redact: true
    field :refresh_token, :string, redact: true
    field :access_expires_at, :utc_datetime_usec
    field :inserted_at, :utc_datetime_usec
    belongs_to :user, User
  end

  # Longer than those waiting for the same lock can take: each may ask the Hub.
  @lock_opts [timeout: 60_000]

  @doc """
  The User behind a browser's token and until when that is certain.
  `:unavailable` means the Hub gave no proper answer; the session stands.
  """
  @spec current_user(String.t() | nil) ::
          {:ok, User.t(), DateTime.t()} | :sign_in_required | :unavailable
  def current_user(nil), do: :sign_in_required

  def current_user(token) do
    case Repo.one(by_token(token)) do
      nil -> :sign_in_required
      session -> if live?(session), do: signed_in(session), else: renew(token)
    end
  end

  @doc """
  Someone came back from the Hub in a browser holding `token` (nil for none).
  The same User keeps their session; anyone else's ends and a new one starts.
  Returns the token to hold and whether it is the same one.
  """
  @spec sign_in(String.t() | nil, Hub.tokens()) :: {:kept | :new, String.t()}
  def sign_in(token, tokens) do
    {:ok, {result, replaced}} =
      Repo.transaction(fn ->
        user = save_user(tokens)
        had = token && Repo.one(lock(by_token(token)), @lock_opts)
        {start_or_keep(had, token, user, tokens), had && had.refresh_token}
      end)

    if replaced, do: Hub.revoke(replaced)
    result
  end

  defp save_user(tokens) do
    Repo.insert!(
      %User{
        sub: tokens.sub,
        username: tokens.username,
        time_zone: TimeZone.default(),
        signed_in_at: Clock.now(),
        inserted_at: Clock.now()
      },
      on_conflict:
        from(u in User,
          update: [
            set: [
              username: fragment("EXCLUDED.username"),
              signed_in_at: fragment("EXCLUDED.signed_in_at"),
              time_zone: fragment("COALESCE(?, EXCLUDED.time_zone)", u.time_zone)
            ]
          ]
        ),
      conflict_target: :sub,
      returning: true
    )
  end

  defp start_or_keep(%{user_id: id} = session, token, %{id: id}, tokens) do
    save_tokens(session, tokens)
    {:kept, token}
  end

  defp start_or_keep(had, _token, user, tokens) do
    if had, do: Repo.delete!(had)
    token = Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

    Repo.insert!(%__MODULE__{
      token_hash: hash(token),
      user_id: user.id,
      refresh_token: tokens.refresh_token,
      access_expires_at: tokens.access_expires_at,
      inserted_at: Clock.now()
    })

    {:new, token}
  end

  defp renew(token) do
    {:ok, result} =
      Repo.transaction(
        fn ->
          session = Repo.one(lock(by_token(token)), @lock_opts)

          cond do
            !session -> :sign_in_required
            # Another request renewed it while this one waited for the lock.
            live?(session) -> signed_in(session)
            true -> renew_at_hub(session)
          end
        end,
        @lock_opts
      )

    result
  end

  defp renew_at_hub(session) do
    case Hub.renew(session.refresh_token, session.user.sub) do
      {:ok, tokens} ->
        session |> save_tokens(tokens) |> signed_in()

      :refused ->
        Repo.delete!(session)
        :sign_in_required

      :unavailable ->
        :unavailable
    end
  end

  defp save_tokens(session, tokens) do
    session
    |> Ecto.Changeset.change(Map.take(tokens, [:refresh_token, :access_expires_at]))
    |> Repo.update!()
  end

  defp signed_in(session), do: {:ok, session.user, session.access_expires_at}
  defp live?(session), do: DateTime.after?(session.access_expires_at, Clock.now())

  defp by_token(token) do
    from s in __MODULE__,
      join: u in assoc(s, :user),
      where: s.token_hash == ^hash(token),
      preload: [user: u]
  end

  defp lock(query), do: from([s] in query, lock: fragment("FOR UPDATE OF ?", s))
  defp hash(token), do: :crypto.hash(:sha256, token)
end
