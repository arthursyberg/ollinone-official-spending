defmodule SpendingWeb.Alerts do
  @moduledoc "Alerts in words: `strip/1` for the Overview, and `text/2` and `path/1` for each kind."
  use SpendingWeb, :html
  alias Spending.{Account, Alert, Category, Money, Transaction}
  alias SpendingWeb.{Recurring, SyncStatus}

  @doc "The most pressing one in a strip that leads to all of them, or nothing."
  attr :alerts, :list, required: true, doc: "from `Spending.Alerts.check/1`"

  def strip(assigns) do
    ~H"""
    <.link :if={@alerts != []} navigate={~p"/alerts"} class="alert-strip" id="alerts-strip">
      <.icon name="alert" size={20} />
      <span>{text(hd(@alerts))}</span>
      <span class="more">
        {ngettext("See your Alert", "See all %{count} Alerts", length(@alerts))}
      </span>
    </.link>
    """
  end

  @doc "What a kind is called."
  def kind(:connection), do: gettext("Broken connections")
  def kind(:below), do: gettext("Accounts that may go below zero")
  def kind(:budget), do: gettext("Budgets nearly spent")
  def kind(:large), do: gettext("Large Transactions")
  def kind(:low), do: gettext("Low balances")
  def kind(:due), do: gettext("Bills due")
  def kind(:missed), do: gettext("Missed bills")
  def kind(:rise), do: gettext("Price rises")
  def kind(:new), do: gettext("New subscriptions")

  @doc "What the problem is."
  @spec text(Alert.t()) :: String.t()
  def text(%{kind: :connection, about: %{error: nil, connection: connection}}),
    do: SyncStatus.problem(connection)

  def text(%{kind: :connection, about: %{error: error, connection: connection}}),
    do: SyncStatus.said(error, connection.accounts)

  def text(%{kind: :below, about: %{forecast: forecast}}) do
    gettext("%{account} may go below zero around %{day}. This is an estimate.",
      account: Account.name(forecast.account),
      day: day(forecast.below)
    )
  end

  def text(%{kind: :budget, about: %{plan: %{budget: budget}, line: line}}) do
    values = [
      budget: budget_name(budget),
      category: Category.full_name(line.category),
      amount: Money.format(Decimal.abs(line.left), budget.currency),
      limit: Money.format(line.limit, budget.currency)
    ]

    if Decimal.negative?(line.left),
      do: gettext("%{budget}: %{category} is %{amount} over its limit of %{limit}.", values),
      else: gettext("%{budget}: %{category} has %{amount} left of %{limit}.", values)
  end

  def text(%{kind: :large, about: %{transaction: transaction}}) do
    values = [
      amount: Money.format(Decimal.abs(transaction.amount), transaction.account.currency),
      name: Transaction.name(transaction),
      account: Account.label(transaction.account),
      day: day(transaction.date)
    ]

    if Decimal.negative?(transaction.amount),
      do: gettext("%{amount} went out of %{account} on %{day}: %{name}.", values),
      else: gettext("%{amount} came in to %{account} on %{day}: %{name}.", values)
  end

  def text(%{kind: :low, about: %{account: account, limit: limit}}) do
    gettext("%{account} has %{amount}, which is less than %{limit}.",
      account: Account.name(account),
      amount: Money.format(account.balance, account.currency),
      limit: Money.format(limit, account.currency)
    )
  end

  def text(%{kind: :due, about: %{plan: plan}}) do
    gettext("%{name}, %{amount}, is due on %{day}.",
      name: plan.name,
      amount: price(plan.amount, plan),
      day: day(plan.next)
    )
  end

  def text(%{kind: :missed, about: %{plan: plan}}) do
    gettext("%{name} was expected on %{day}, but hasn't come.",
      name: plan.name,
      day: day(plan.missed)
    )
  end

  def text(%{kind: :rise, about: %{plan: %{rise: rise} = plan}}) do
    gettext("%{name} went up from %{from} to %{to} on %{day}.",
      name: plan.name,
      from: price(rise.from, plan),
      to: price(rise.to, plan),
      day: day(rise.on)
    )
  end

  def text(%{kind: :new, about: %{plan: plan}}) do
    gettext("%{name} is new: %{amount}, %{cadence}.",
      name: plan.name,
      amount: price(plan.amount, plan),
      cadence: plan.cadence |> Recurring.cadence() |> String.downcase()
    )
  end

  defp budget_name(%{shared_by: nil, name: name}), do: name

  defp budget_name(%{shared_by: owner, name: name}),
    do: gettext("%{budget} (%{owner}'s)", budget: name, owner: owner)

  defp price(amount, plan), do: Money.format(Decimal.abs(amount), plan.account.currency)

  @doc "Where the User can look at it."
  @spec path(Alert.t()) :: String.t()
  def path(%{kind: :connection}), do: ~p"/connections"

  def path(%{kind: :below, about: %{forecast: forecast}}),
    do: ~p"/forecast?account=#{forecast.account.id}"

  def path(%{kind: :budget}), do: ~p"/budgets"
  def path(%{kind: :large, about: %{transaction: t}}), do: ~p"/transactions/#{t}"
  def path(%{kind: :low, about: %{account: account}}), do: ~p"/accounts/#{account}"
  def path(%{about: %{plan: plan}}), do: Recurring.path(plan)
end
