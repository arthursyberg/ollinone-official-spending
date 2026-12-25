defmodule Spending.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    children =
      [
        {Phoenix.PubSub, name: Spending.PubSub},
        {Registry, keys: :unique, name: Spending.Registry}
      ] ++ instance() ++ [SpendingWeb.Endpoint]

    Supervisor.start_link(children, strategy: :one_for_one, name: Spending.Supervisor)
  end

  # Tests set no Spending.Config here, and start instances of their own.
  defp instance do
    case Application.fetch_env(:spending, Spending.Config) do
      {:ok, config} -> [{Spending.Instance, config: struct!(Spending.Config, config)}]
      :error -> []
    end
  end

  @impl true
  def config_change(changed, _new, removed) do
    SpendingWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
