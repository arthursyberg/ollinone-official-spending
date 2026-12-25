defmodule Spending.Repo do
  use Ecto.Repo, otp_app: :spending, adapter: Ecto.Adapters.Postgres

  # Mix's ecto.* tasks run without an instance, so they need the URL here.
  @impl true
  def init(_context, opts) do
    case Application.fetch_env(:spending, Spending.Config) do
      {:ok, config} -> {:ok, Keyword.put_new(opts, :url, config[:database_url])}
      :error -> {:ok, opts}
    end
  end

  # Every query goes to the database of the instance this process belongs to.
  defoverridable get_dynamic_repo: 0

  @impl true
  def get_dynamic_repo do
    Process.get({__MODULE__, :dynamic_repo}) || Spending.Instance.current().repo
  end
end
