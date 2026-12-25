defmodule Spending.Alerts.Check do
  @moduledoc "Looks for one User's Alerts again, and tells their open pages. Nobody else's hear of it."
  use Oban.Worker, queue: :alerts, max_attempts: 1
  alias Spending.{Alerts, Jobs, Repo, User}

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"user_id" => id}} = job) do
    if user = Repo.get(User, id) do
      Alerts.check(user)
      Alerts.tell(user)
    else
      # They were deleted.
      Jobs.forget(job)
    end

    :ok
  end
end
