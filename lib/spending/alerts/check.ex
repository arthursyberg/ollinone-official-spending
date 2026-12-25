defmodule Spending.Alerts.Check do
  @moduledoc "Looks for one User's Alerts again, and tells their open pages. Nobody else's hear of it."
  use Oban.Worker, queue: :alerts, max_attempts: 1
  alias Spending.{Alerts, Repo, User}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => id}}) do
    # They may be gone.
    if user = Repo.get(User, id) do
      Alerts.check(user)
      Alerts.tell(user)
    end

    :ok
  end
end
