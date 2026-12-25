defmodule SpendingWeb.SharedTransaction do
  @moduledoc """
  A Transaction in an Account that somebody shares with this User: to look at, with
  nothing to change. The bank's own text isn't shown, as its owner may have given it
  another name.
  """
  use SpendingWeb, :html
  alias Spending.{Account, Receipts, Refunds, Transaction, Transfers}

  @doc "What it is linked to, as far as the User can see that too, and its receipts."
  def links(user, transaction) do
    %{
      other: Transfers.other(user, transaction),
      purchase: transaction.refund && Refunds.purchase(user, transaction),
      refunds: Refunds.refunds(user, transaction),
      receipts: Receipts.list(user, transaction.id),
      user: user
    }
  end

  attr :transaction, Transaction, required: true
  attr :links, :map, required: true, doc: "from `links/2`"

  def panel_of(assigns) do
    ~H"""
    <.panel title={Transaction.name(@transaction)} class="form" id="shared">
      <.amount
        class="balance"
        value={@transaction.amount}
        currency={@transaction.account.currency}
        signed
      />
      <p>
        {day(@transaction.date)},
        <.link navigate={~p"/accounts/#{@transaction.account}"}>
          {Account.label(@transaction.account)}
        </.link>
      </p>
      <p :if={@transaction.pending}>{gettext("Pending: the bank hasn't settled it yet.")}</p>
      <p class="sorted">
        <.parts
          parts={Transaction.parts(@transaction)}
          currency={@transaction.account.currency}
        />
        <.tags tags={Transaction.tags(@transaction)} />
      </p>
      <p :if={note(@transaction)} id="note" class="note">{note(@transaction)}</p>
      <p :if={@links.other} id="other-side">
        {gettext("This money moved between Accounts. The other side is:")}
        <.transaction_line transaction={@links.other} />
      </p>
      <p :if={@links.purchase} id="purchase">
        {gettext("This pays back:")} <.transaction_line transaction={@links.purchase} />
      </p>
      <p :for={refund <- @links.refunds} class="paid-back">
        {gettext("Paid back by:")} <.transaction_line transaction={refund} />
      </p>
      <div :if={@links.receipts != []} id="receipts" class="receipts">
        <p>{gettext("Receipts:")}</p>
        <ul class="rows">
          <li :for={receipt <- @links.receipts} :key={receipt.id} id={"shared-receipt-#{receipt.id}"}>
            <SpendingWeb.ReceiptsComponent.receipt receipt={receipt} user={@links.user} />
          </li>
        </ul>
      </div>
      <p>
        {if Account.frozen?(@transaction.account),
          do: gettext("Its User was deleted, so nobody can change this."),
          else: gettext("Only %{owner} can change this.", owner: @transaction.account.shared_by)}
      </p>
    </.panel>
    """
  end

  defp note(%{edit: %{note: note}}) when note != "", do: note
  defp note(_), do: nil
end
