defmodule SpendingWeb.SyncNow do
  @moduledoc "What the sync button at the top of every page does, for all of the User's banks."
  use SpendingWeb, :verified_routes
  use Gettext, backend: SpendingWeb.Gettext
  import Phoenix.LiveView
  import SpendingWeb.SyncStatus, only: [moment: 2]
  alias Spending.Connections

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     attach_hook(socket, :sync_all, :handle_event, fn
       "sync_all", _params, socket -> {:halt, sync(socket, socket.assigns.current_user)}
       _, _, socket -> {:cont, socket}
     end)}
  end

  defp sync(socket, user) do
    connections = Connections.list(user)

    cond do
      # What is to be done is said there.
      connections == [] or Enum.any?(connections, &(&1.problem in [:refused, :unpaid])) ->
        push_navigate(socket, to: ~p"/connections")

      Enum.all?(connections, &Connections.possible_at/1) ->
        next = connections |> Enum.map(&Connections.possible_at/1) |> Enum.min(DateTime)

        put_flash(
          socket,
          :info,
          gettext("Today's syncs are used up. The next one is possible on %{time}.",
            time: moment(next, user)
          )
        )

      true ->
        for connection <- connections, do: Connections.sync_now(user, connection.id)

        put_flash(
          socket,
          :info,
          gettext("Asking your banks for something new. It shows up here by itself.")
        )
    end
  end
end
