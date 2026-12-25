defmodule Spending.Loan do
  @moduledoc """
  When a loan with an interest rate is paid off, if it goes on being paid as now.
  What is paid each month is what the User said, or else the middle one of the last
  three months with Credits in the Account. Interest is added once a month.
  """
  import Ecto.Query
  alias Spending.{Access, Account, Money, Repo, TimeZone}

  @most_months 1200
  @lately_days 125

  @type payoff :: %{
          payment: Decimal.t() | nil,
          guessed: boolean,
          paid_off: Date.t() | :never | :unknown | :nothing_owed
        }

  @doc """
  For the User's own Account with its balance. nil if it is no loan with an interest
  rate, or somebody else's: what they typed about it is theirs.
  `paid_off` is `:never` if the payment doesn't lower it, and `:unknown` without one.
  """
  @spec payoff(Spending.User.t(), Account.t()) :: payoff | nil
  def payoff(user, %Account{interest_rate: rate} = account) do
    if Account.kind(account) == :loan and rate != nil and account.shared_by == nil do
      today = TimeZone.today(user)
      payment = account.monthly_payment || paid_lately(user, account, today)

      paid_off =
        cond do
          not Decimal.negative?(account.balance) ->
            :nothing_owed

          payment == nil ->
            :unknown

          true ->
            owed = Decimal.abs(account.balance)

            case months(owed, rate, payment, Money.decimals(account.currency)) do
              :never -> :never
              months -> Date.shift(today, month: months)
            end
        end

      %{payment: payment, guessed: account.monthly_payment == nil, paid_off: paid_off}
    end
  end

  @doc "How many payments it takes."
  @spec months(Decimal.t(), Decimal.t(), Decimal.t(), non_neg_integer) :: pos_integer | :never
  def months(owed, rate, payment, decimals) do
    monthly = Decimal.div(rate, 1200)

    Enum.reduce_while(1..@most_months, owed, fn n, owed ->
      interest = owed |> Decimal.mult(monthly) |> Decimal.round(decimals)
      left = owed |> Decimal.add(interest) |> Decimal.sub(payment)

      cond do
        not Decimal.positive?(left) -> {:halt, n}
        not Decimal.lt?(left, owed) -> {:halt, :never}
        true -> {:cont, left}
      end
    end)
    |> then(&if is_integer(&1), do: &1, else: :never)
  end

  defp paid_lately(user, account, today) do
    this_month = Date.beginning_of_month(today)

    months =
      user
      |> Access.transactions()
      |> exclude(:preload)
      |> where([transaction: t], t.account_id == ^account.id and t.amount > 0 and not t.pending)
      |> where([transaction: t], t.date >= ^Date.add(today, -@lately_days) and t.date <= ^today)
      |> group_by([transaction: t], fragment("date_trunc('month', ?)::date", t.date))
      |> select([transaction: t], {
        type(fragment("date_trunc('month', ?)::date", t.date), :date),
        sum(t.amount)
      })
      |> Repo.all()
      |> Enum.sort_by(&elem(&1, 0), {:desc, Date})

    # This month may have more to come.
    whole = Enum.reject(months, &(elem(&1, 0) == this_month))
    months = if whole == [], do: months, else: Enum.take(whole, 3)

    months
    |> Enum.map(&elem(&1, 1))
    |> Enum.sort(Decimal)
    |> Enum.at(div(length(months), 2))
  end
end
