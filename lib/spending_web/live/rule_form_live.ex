defmodule SpendingWeb.RuleFormLive do
  @moduledoc """
  Adds a Rule or changes one. Sending the form saves nothing yet: it shows what
  the Rule would change, and then the User says whether past Transactions change too.
  """
  use SpendingWeb, :live_view
  alias Spending.{Access, Account, Categories, Money, Rule, Rules, Transaction}

  # As many as are shown. All are counted.
  @most 50

  @impl true
  def mount(params, _session, socket) do
    user = socket.assigns.current_user

    {title, rule} =
      case socket.assigns.live_action do
        :new -> {gettext("Add a Rule"), %Rule{splits: []}}
        :edit -> {gettext("Change a Rule"), Rules.get!(user, params["id"])}
      end

    {:ok,
     socket
     |> assign(page_title: title, rule: rule, currency: Rules.currency(user), preview: nil)
     |> load_choices()
     |> put_form(Rules.change(user, rule))}
  end

  defp load_choices(socket) do
    %{current_user: user, rule: rule} = socket.assigns
    keep = [rule.category_id | Enum.map(rule.splits, & &1.category_id)]

    accounts =
      for account <- user |> Access.accounts(:change) |> Spending.Repo.all(),
          do: {Account.name(account), account.id}

    assign(socket, categories: Categories.choices(user, keep), accounts: Enum.sort(accounts))
  end

  @impl true
  def handle_event("change", %{"rule" => params}, socket) do
    %{current_user: user, rule: rule} = socket.assigns
    {:noreply, socket |> assign(:preview, nil) |> put_form(Rules.change(user, rule, params))}
  end

  def handle_event("preview", %{"rule" => params}, socket) do
    %{current_user: user, rule: rule} = socket.assigns

    case Rules.preview(user, rule, params) do
      {:ok, %{matches: matches, changes: changes}} ->
        preview = %{
          params: params,
          matches: matches,
          count: length(changes),
          changes: Enum.take(changes, @most)
        }

        {:noreply,
         socket |> assign(:preview, preview) |> put_form(Rules.change(user, rule, params))}

      {:error, changeset} ->
        {:noreply, wrong(socket, changeset)}
    end
  end

  # What is saved is what was previewed.
  def handle_event("save", %{"past" => past}, %{assigns: %{preview: %{params: params}}} = socket) do
    %{current_user: user, rule: rule} = socket.assigns

    case Rules.save(user, rule, params, past: past == "true") do
      {:ok, _} -> {:noreply, push_navigate(socket, to: ~p"/rules")}
      {:error, changeset} -> {:noreply, wrong(socket, changeset)}
    end
  end

  # The form changed just before.
  def handle_event("save", _params, socket), do: {:noreply, socket}

  defp wrong(socket, changeset),
    do: socket |> assign(:preview, nil) |> load_choices() |> put_form(changeset)

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: :rule, id: "rule"))

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:rules} title={@page_title}>
      <.panel title={@page_title} class="form">
        <.form for={@form} phx-change="change" phx-submit="preview">
          <h3>{gettext("If all of this fits")}</h3>
          <p>{gettext("What you leave empty makes no difference.")}</p>
          <.input
            field={@form[:merchant]}
            label={gettext("Merchant, as it was called before anyone renamed it")}
            maxlength="200"
            autocomplete="off"
          />
          <.input
            field={@form[:text]}
            label={gettext("Words in the name or the bank's text")}
            maxlength="200"
            autocomplete="off"
          />
          <.input
            field={@form[:direction]}
            type="select"
            label={gettext("Which way the money went")}
            options={[
              {gettext("Either way"), ""},
              {gettext("Out"), "debit"},
              {gettext("In"), "credit"}
            ]}
          />
          <.input
            field={@form[:min_text]}
            label={gettext("Lowest amount")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input
            field={@form[:max_text]}
            label={gettext("Highest amount")}
            inputmode="decimal"
            autocomplete="off"
          />
          <.input
            field={@form[:account_id]}
            type="select"
            label={gettext("Account")}
            options={[{gettext("Any Account"), ""} | @accounts]}
          />
          <h3>{gettext("Then set")}</h3>
          <.input
            field={@form[:category_id]}
            type="select"
            label={gettext("Category")}
            options={[{gettext("As it is"), ""} | @categories]}
          />
          <.splits form={@form} categories={@categories} said={@form.source.action != nil} />
          <.input
            field={@form[:tags_text]}
            label={gettext("Tags, with commas between")}
            autocomplete="off"
          />
          <.input
            field={@form[:new_name]}
            label={gettext("New name")}
            maxlength="200"
            autocomplete="off"
          />
          <div class="actions">
            <.button type="submit">{gettext("Show what it changes")}</.button>
            <.button navigate={~p"/rules"}>{gettext("Cancel")}</.button>
          </div>
        </.form>
      </.panel>
      <div role="status">
        <.preview :if={@preview} preview={@preview} />
      </div>
    </Layouts.app>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true
  attr :categories, :list, required: true
  attr :said, :boolean, required: true

  # What is wrong is only `said` once the form was sent, though a new row has it already.
  defp splits(assigns) do
    ~H"""
    <fieldset class="field splits">
      <legend>{gettext("Parts for other Categories")}</legend>
      <.inputs_for :let={split} field={@form[:splits]}>
        <div class="split">
          <input type="hidden" name="rule[splits_sort][]" value={split.index} />
          <.input
            field={said(split[:category_id], @said)}
            type="select"
            label={gettext("Category of part %{number}", number: split.index + 1)}
            options={[{gettext("Choose a Category"), ""} | @categories]}
          />
          <.input
            field={said(split[:percent], @said)}
            label={gettext("Percent of part %{number}", number: split.index + 1)}
            inputmode="numeric"
            autocomplete="off"
          />
          <.button
            name="rule[splits_drop][]"
            value={split.index}
            phx-click={JS.dispatch("change")}
            aria-label={gettext("Take away part %{number}", number: split.index + 1)}
          >
            {gettext("Take away")}
          </.button>
        </div>
      </.inputs_for>
      <input type="hidden" name="rule[splits_drop][]" />
      <.errors field={said(@form[:splits], @said)} />
      <p>{gettext("The rest stays in the Transaction's own Category.")}</p>
      <.button name="rule[splits_sort][]" value="new" phx-click={JS.dispatch("change")}>
        {gettext("Split off a part")}
      </.button>
    </fieldset>
    """
  end

  defp said(field, said), do: if(said, do: field, else: %{field | errors: []})

  attr :preview, :map, required: true

  defp preview(assigns) do
    ~H"""
    <.panel title={gettext("What it changes")} id="preview">
      <p>
        {ngettext(
          "It matches 1 past Transaction.",
          "It matches %{count} past Transactions.",
          @preview.matches
        )}
        <%= if @preview.count > 0 do %>
          {ngettext("1 would change:", "%{count} would change:", @preview.count)}
        <% else %>
          {gettext(
            "None would change: they are like this already, or you or a Rule above this one decided."
          )}
        <% end %>
      </p>
      <ul class="rows changes">
        <li :for={{was, is} <- @preview.changes} id={"change-#{was.id}"}>
          <span>
            <b>{Transaction.name(was)}</b>
            <small>
              {day(was.date)}, {Account.name(was.account)}, {Money.format(
                was.amount,
                was.account.currency
              )}
            </small>
          </span>
          <.state label={gettext("Now")} transaction={was} />
          <.state label={gettext("Then")} transaction={is} />
        </li>
      </ul>
      <p :if={@preview.count > length(@preview.changes)}>
        {ngettext(
          "And 1 more.",
          "And %{count} more.",
          @preview.count - length(@preview.changes)
        )}
      </p>
      <div class="actions">
        <.button
          :if={@preview.count > 0}
          id="save-past"
          phx-click="save"
          phx-value-past="true"
          data-confirm={
            gettext(
              "Change past Transactions? You can undo it on the Transactions page, until you change something else."
            )
          }
        >
          {ngettext("Save, and change this one", "Save, and change these %{count}", @preview.count)}
        </.button>
        <.button id="save-new" phx-click="save" phx-value-past="false">
          {gettext("Save, only for new Transactions")}
        </.button>
      </div>
    </.panel>
    """
  end

  attr :label, :string, required: true
  attr :transaction, Transaction, required: true

  defp state(assigns) do
    ~H"""
    <div class="state">
      <small>{@label}</small>
      <b>{Transaction.name(@transaction)}</b>
      <.parts parts={Transaction.parts(@transaction)} currency={@transaction.account.currency} />
      <.tags tags={Transaction.tags(@transaction)} />
    </div>
    """
  end
end
