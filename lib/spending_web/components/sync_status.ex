defmodule SpendingWeb.SyncStatus do
  @moduledoc "How current what came from SimpleFIN is, and what is wrong with it. Only for the User whose Connection it is."
  use SpendingWeb, :html
  alias Spending.{Account, Connection, Locale, SimpleFIN, TimeZone, User}

  @doc "When an Account last updated, on its owner's clock."
  attr :account, Account, required: true
  attr :user, User, required: true

  def updated(assigns) do
    ~H"""
    {if @account.synced_at,
      do: gettext("Updated %{time}", time: moment(@account.synced_at, @user)),
      else: gettext("Not updated yet")}
    """
  end

  @doc "What keeps the whole Connection from syncing, or nil."
  def problem(%Connection{problem: :refused}),
    do:
      gettext(
        "SimpleFIN no longer accepts this connection. Make a new setup token there and connect again."
      )

  def problem(%Connection{problem: :unpaid}),
    do:
      gettext("SimpleFIN wants to be paid before it sends anything. Look at your account there.")

  def problem(%Connection{problem: :unavailable}),
    do: gettext("SimpleFIN gives no proper answer now. Spending will try again by itself.")

  def problem(_), do: nil

  @doc "What the last sync reported, each with what to do about it."
  attr :errors, :list, required: true
  attr :accounts, :list, required: true, doc: "to name the one an error is about"
  attr :link, :boolean, default: true, doc: "to the page of an Account where its User can answer"

  def reported(assigns) do
    ~H"""
    <ul :if={@errors != []} class="problems">
      <li :for={error <- @errors}>
        <p>{said(error, @accounts)}</p>
        <p :if={advice(error)}>
          {advice(error)}
          <.link href={SimpleFIN.manage_url()} target="_blank" rel="noopener noreferrer">
            {gettext("Open SimpleFIN in a new tab")}
          </.link>
        </p>
        <p :if={account = @link && missing(error, @accounts)}>
          {gettext("If you closed it at your bank, say so on its page:")}
          <.link navigate={~p"/accounts/#{account}"}>{Account.name(account)}</.link>
        </p>
      </li>
    </ul>
    """
  end

  # The Account that SimpleFIN no longer has, if the error says so of one.
  defp missing(%{"code" => "own.missing", "account_id" => id}, accounts),
    do: Enum.find(accounts, &(&1.source_id == id))

  defp missing(_, _), do: nil

  @doc "One error in words. `accounts` are to name the one it is about."
  def said(%{"code" => "own." <> _ = code, "message" => message} = error, accounts) do
    account = Enum.find(accounts, &(&1.source_id == error["account_id"]))
    (account && Connection.own_message(code, Account.name(account))) || message
  end

  def said(%{"message" => message} = error, accounts) do
    account = Enum.find(accounts, &(&1.source_id == error["account_id"]))

    if name = error["institution"] || (account && Account.name(account)),
      do: gettext("SimpleFIN says about %{bank}: %{message}", bank: name, message: message),
      else: gettext("SimpleFIN says: %{message}", message: message)
  end

  defp advice(%{"code" => "own." <> _}), do: nil

  defp advice(%{"code" => "con." <> _}),
    do:
      gettext("Sign in to this bank again at SimpleFIN. What is missing then comes in by itself.")

  defp advice(%{"code" => "act." <> _}),
    do:
      gettext(
        "Spending asks again at the next sync. If this stays, look at this Account at SimpleFIN."
      )

  defp advice(_),
    do:
      gettext("Spending asks again at the next sync. If this stays, look at your account there.")

  @doc "Whether the first sync isn't done, so that what seems to be missing may still come."
  def still_coming?(connection), do: connection.first_synced_at == nil

  @doc "Which days of an Account may lack Transactions for good."
  attr :account, Account, required: true
  attr :user, User, required: true

  def gaps(assigns) do
    ~H"""
    <ul :if={@account.gaps != []} class="problems">
      <li :for={gap <- @account.gaps}>
        {gettext(
          "%{account} may lack Transactions from %{from} to %{to}: SimpleFIN no longer had them. Totals for those days may be wrong.",
          account: Account.name(@account),
          from: day(TimeZone.local(gap.from, @user)),
          to: day(TimeZone.local(gap.to, @user))
        )}
      </li>
    </ul>
    """
  end

  @doc "All of the above for one Account's page. `connection` is nil once it feeds nothing."
  attr :account, Account, required: true
  attr :connection, Connection, default: nil
  attr :user, User, required: true

  def account_status(assigns) do
    ~H"""
    <p :if={@account.synced_at || @connection}><.updated account={@account} user={@user} /></p>
    <%= if @connection do %>
      <p :if={problem(@connection)} class="problem">{problem(@connection)}</p>
      <.reported
        errors={Enum.filter(@connection.errors, &Connection.error_about?(&1, @account))}
        accounts={[@account]}
        link={false}
      />
      <div :if={Enum.any?(@connection.errors, &missing(&1, [@account]))} class="actions">
        <.button phx-click="closed" phx-value-closed="true">{gettext("It is closed")}</.button>
      </div>
    <% end %>
    <div :if={@account.closed && !@account.shared_by} id="closed">
      <p>
        {gettext(
          "You said that this Account is closed. It stays as it is, and goes on by itself if SimpleFIN has it again."
        )}
      </p>
      <div class="actions">
        <.button phx-click="closed" phx-value-closed="false">{gettext("It isn't closed")}</.button>
      </div>
    </div>
    <.gaps :if={!(@connection && still_coming?(@connection))} account={@account} user={@user} />
    <p :if={
      !Account.manual?(@account) && !@account.simplefin_connection_id &&
        !Account.frozen?(@account) && !(@account.closed && !@account.shared_by)
    }>
      {gettext("SimpleFIN is disconnected, so this no longer updates.")}
      <.link :if={@account.user_id == @user.id} navigate={~p"/connections"}>
        {gettext("Connect again")}
      </.link>
    </p>
    <p :if={@connection}>
      <.link navigate={~p"/connections"}>{gettext("See its SimpleFIN Connection")}</.link>
    </p>
    """
  end

  @doc "A time as text, on the User's clock."
  def moment(time, user) do
    time = TimeZone.local(time, user)
    gettext("%{date} at %{time}", date: day(time), time: Locale.time(time))
  end
end
