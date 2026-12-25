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

  @doc """
  Runs the functions at the same time, each with a connection of its own, and gives what
  each comes to. For a page that asks for much that doesn't depend on each other. Not in
  a transaction, and three at most, as others need connections too.
  """
  @spec together([(-> any)]) :: [any]
  def together([_ | _] = functions) when length(functions) <= 3 do
    functions
    |> Enum.map(fn function ->
      Task.async(fn ->
        try do
          {:ok, function.()}
        rescue
          error -> {:error, error, __STACKTRACE__}
        end
      end)
    end)
    |> Task.await_many(:infinity)
    |> Enum.map(fn
      {:ok, result} -> result
      # As if it had been asked for here, so that a page can tell what went wrong
      {:error, error, stack} -> reraise error, stack
    end)
  end

  @impl true
  def get_dynamic_repo do
    Process.get({__MODULE__, :dynamic_repo}) || Spending.Instance.current().repo
  end
end
