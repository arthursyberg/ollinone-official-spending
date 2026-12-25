defmodule Spending.Forecast do
  @moduledoc """
  What each Account of a User may come to, up to 12 months ahead. It is always an
  estimate, made only of what the User can see here: the balance now, their Recurring
  Transactions and what is typical besides those (`Spending.ForecastPlan` works it out).
  Nothing is stored, so the same data always gives the same forecast.

  It is about the Accounts that the User counts as their own, without loans and
  investments: what comes and goes there doesn't say what they are worth. Nor is it about
  one that is closed or a Deleted User's, where nothing changes any more.
  """
  import Ecto.Query

  alias Spending.{
    Access,
    Account,
    Accounts,
    ForecastPlan,
    OneOff,
    Recurring,
    Repo,
    TimeZone,
    Totals,
    User
  }

  @kinds [:checking, :savings, :card, :other]
  @warned_days 30

  @doc "The forecast of each Account, the oldest Account first."
  @spec list(User.t()) :: [ForecastPlan.t()]
  def list(user), do: list(user, Accounts.list(user), Recurring.list(user))

  @doc "The same, from what `Accounts.list/1` and `Recurring.list/1` gave."
  @spec list(User.t(), [Account.t()], [Spending.RecurringPlan.t()]) :: [ForecastPlan.t()]
  def list(user, accounts, plans) do
    today = TimeZone.today(user)

    accounts =
      Enum.filter(
        accounts,
        &(&1.counted and Account.kind(&1) in @kinds and not &1.closed and not Account.frozen?(&1))
      )

    ids = Enum.map(accounts, & &1.id)
    began = began(user, ids)

    periods =
      for period <- ForecastPlan.periods(today),
          do: {period, Map.new(Totals.by(user, %{period: period, accounts: ids}, :account))}

    plans = Enum.group_by(plans, & &1.account_id)

    for account <- accounts do
      came =
        for {period, totals} <- periods,
            do: {period, if(t = totals[account.id], do: t.net, else: Decimal.new(0))}

      ForecastPlan.new(account, plans[account.id] || [], came, began[account.id], today)
    end
  end

  # The day of the first Transaction in each
  defp began(user, ids) do
    user
    |> Access.transactions()
    |> exclude(:preload)
    |> where([transaction: t], t.account_id in ^ids)
    |> group_by([transaction: t], t.account_id)
    |> select([transaction: t], {t.account_id, min(t.date)})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  Those to warn their User of: they have money now, but may go below zero in the next
  #{@warned_days} days. Not one of somebody else, as its balance has what is Hidden in it.
  """
  @spec short([ForecastPlan.t()]) :: [ForecastPlan.t()]
  def short(forecasts) do
    for %{below: %Date{} = day, today: today} = forecast <- forecasts,
        forecast.account.shared_by == nil,
        Date.diff(day, today) in 1..@warned_days,
        do: forecast
  end

  @doc "A one-off cost, or money coming in, to try in one of the forecasts, which is never stored."
  @spec change([ForecastPlan.t()], map) :: Ecto.Changeset.t()
  def change(forecasts, params \\ %{}), do: OneOff.changeset(%OneOff{}, params, forecasts)

  @doc "The forecasts as they would be with it."
  @spec try_out([ForecastPlan.t()], map) ::
          {:ok, OneOff.t(), [ForecastPlan.t()]} | {:error, Ecto.Changeset.t()}
  def try_out(forecasts, params) do
    with {:ok, one_off} <- forecasts |> change(params) |> Ecto.Changeset.apply_action(:insert) do
      tried =
        for forecast <- forecasts do
          if forecast.account.id == one_off.account_id,
            do: ForecastPlan.add(forecast, one_off.date, OneOff.signed(one_off)),
            else: forecast
        end

      {:ok, one_off, tried}
    end
  end
end
