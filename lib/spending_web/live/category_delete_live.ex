defmodule SpendingWeb.CategoryDeleteLive do
  @moduledoc """
  Deletes a Category this User added, after asking where its Transactions go.
  It always asks: not asking would say that nobody uses it.
  """
  use SpendingWeb, :live_view
  alias Spending.{Access, Categories, Category}

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    category = Access.category!(socket.assigns.current_user, id, :change)

    {:ok,
     socket |> assign(page_title: gettext("Delete a Category"), category: category) |> put_form()}
  end

  @impl true
  def handle_event("delete", %{"delete" => %{"to" => to}}, socket) do
    case Categories.delete(socket.assigns.current_user, socket.assigns.category.id, to) do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/categories")}
      {:error, message} -> {:noreply, put_form(socket, to, to: {message, []})}
    end
  end

  defp put_form(socket, to \\ "", errors \\ []) do
    %{current_user: user, category: category} = socket.assigns

    assign(socket,
      form: to_form(%{"to" => to}, as: :delete, id: "delete", errors: errors),
      choices: Categories.other_choices(user, category)
    )
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:categories} title={@page_title}>
      <.panel title={gettext("Delete %{name}", name: Category.name(@category))} class="form">
        <p>
          {gettext(
            "Everyone's Transactions in it move to the Category you choose. Categories inside it stay, on their own. This can't be undone."
          )}
        </p>
        <.form for={@form} phx-submit="delete">
          <.input
            field={@form[:to]}
            type="select"
            label={gettext("Where its Transactions go")}
            options={[{gettext("Choose a Category"), ""} | @choices]}
          />
          <div class="actions">
            <.button type="submit">{gettext("Delete")}</.button>
            <.button navigate={~p"/categories/#{@category}"}>{gettext("Cancel")}</.button>
          </div>
        </.form>
      </.panel>
    </Layouts.app>
    """
  end
end
