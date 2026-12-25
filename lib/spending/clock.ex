defmodule Spending.Clock do
  @moduledoc "The time. Never call `DateTime.utc_now/0` or `Date.utc_today/0`: tests set this one."

  @spec now() :: DateTime.t()
  def now, do: Spending.Instance.current().now.()
end
