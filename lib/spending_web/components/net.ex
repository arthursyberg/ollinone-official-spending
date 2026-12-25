defmodule SpendingWeb.Net do
  @moduledoc """
  A month's Net, with money in and out beside it, for a page that calls `load/3`
  in its `handle_params`. The month is in the page's address, as a date in it.
  """
  use SpendingWeb, :html
  alias Spending.{Month, Totals}
  alias SpendingWeb.{Selection, Today}

  @doc "Assigns `:net` for the month in `params`, or else this month. `accounts` are ids; all without."
  def load(socket, params, accounts \\ nil) do
    user = socket.assigns.current_user

    date =
      case Selection.date(params["month"]) do
        {:ok, date} -> date
        :error -> Today.date(socket)
      end

    selection = %{period: Month.of(user, date)}
    selection = if accounts, do: Map.put(selection, :accounts, accounts), else: selection

    assign(socket, :net, %{
      asked: {params, accounts},
      selection: selection,
      totals: Totals.list(user, selection),
      before: Month.before(user, selection.period).first,
      next: Month.next(user, selection.period).first
    })
  end

  @doc "The same month as it is now."
  def refresh(%{assigns: %{net: %{asked: {params, accounts}}}} = socket),
    do: load(socket, params, accounts)

  @doc "The panel. `path` is the page's own."
  attr :net, :map, required: true
  attr :path, :string, required: true

  def net(assigns) do
    ~H"""
    <.panel title={gettext("Net")} id="net">
      <:aside>
        <.months net={@net} path={&"#{@path}?month=#{&1}"} />
      </:aside>
      <.totals net={@net} />
    </.panel>
    """
  end

  @doc "The month, with ways to the ones around it. `path` gives the address for a date in one."
  attr :net, :map, required: true
  attr :path, :any, required: true

  def months(assigns) do
    ~H"""
    <nav class="months" aria-label={gettext("Months")}>
      <.button patch={@path.(@net.before)} data-shortcut="p">{gettext("Month before")}</.button>
      <b id="period" aria-live="polite">{period(@net.selection.period)}</b>
      <.button patch={@path.(@net.next)} data-shortcut="n">{gettext("Month after")}</.button>
    </nav>
    """
  end

  @doc "What is in the panel."
  attr :net, :map, required: true

  def totals(assigns) do
    ~H"""
    <p :if={@net.totals == []}>{gettext("There are no Transactions in this month.")}</p>
    <div class="net-totals">
      <.total :for={total <- @net.totals} total={total} selection={@net.selection} />
    </div>
    """
  end

  @doc "A period as text, or that of a selection."
  def period(%Date.Range{} = period), do: period(%{period: period})

  def period(selection) do
    case Selection.days(selection) do
      {nil, nil} -> gettext("Any day")
      {first, nil} -> gettext("From %{first} on", first: day(first))
      {nil, last} -> gettext("Until %{last}", last: day(last))
      {first, last} -> gettext("%{first} to %{last}", first: day(first), last: day(last))
    end
  end

  attr :total, Totals, required: true
  attr :selection, :map, required: true

  defp total(%{total: total} = assigns) do
    assigns =
      assign(assigns,
        selection: Map.put(assigns.selection, :currency, total.currency),
        most: Decimal.max(total.in.all, total.out.all)
      )

    ~H"""
    <section class="net-total">
      <.link class="whole" data-total="net" navigate={Selection.path(@selection)}>
        <span class="sr-only">{gettext("Net")}</span>
        <.amount value={@total.net} currency={@total.currency} signed />
      </.link>
      <.way
        way={:in}
        part={@total.in}
        name={gettext("In")}
        rest={gettext("from elsewhere")}
        most={@most}
        selection={@selection}
      />
      <.way
        way={:out}
        part={@total.out}
        name={gettext("Out")}
        rest={gettext("spent")}
        most={@most}
        selection={@selection}
      />
    </section>
    """
  end

  attr :way, :atom, required: true
  attr :part, :map, required: true
  attr :name, :string, required: true
  attr :rest, :string, required: true, doc: "what to call what wasn't moved"
  attr :most, Decimal, required: true, doc: "what the longest bar stands for"
  attr :selection, :map, required: true

  defp way(assigns) do
    assigns = update(assigns, :selection, &Map.put(&1, :way, assigns.way))

    ~H"""
    <div class="way">
      <.link class="all" data-total={@way} navigate={Selection.path(@selection)}>
        <span>{@name}</span>
        <span class="bar" aria-hidden="true">
          <i
            :if={!Decimal.equal?(@part.rest, 0)}
            class={to_string(@way)}
            style={"width: #{share(@part.rest, @most)}%"}
          ></i>
          <i
            :if={!Decimal.equal?(@part.moved, 0)}
            class="moved"
            style={"width: #{share(@part.moved, @most)}%"}
          ></i>
        </span>
        <.amount value={@part.all} currency={@selection.currency} />
      </.link>
      <p>
        <.link
          data-total={"#{@way}-rest"}
          navigate={Selection.path(Map.put(@selection, :moved, false))}
        >
          <.amount value={@part.rest} currency={@selection.currency} /> {@rest}
        </.link>
        <.link
          data-total={"#{@way}-moved"}
          navigate={Selection.path(Map.put(@selection, :moved, true))}
        >
          <.amount value={@part.moved} currency={@selection.currency} />
          {gettext("moved between Accounts")}
        </.link>
      </p>
    </div>
    """
  end

  # Only for drawing
  defp share(amount, most),
    do:
      amount
      |> Decimal.mult(100)
      |> Decimal.div(most)
      |> Decimal.round(2)
      |> Decimal.to_string(:normal)

  @doc "What the Transactions of a selection are, as a title."
  def title(%{everyday: _}), do: gettext("Everyday spending")

  def title(selection) do
    case {selection[:way], selection[:moved]} do
      {nil, nil} -> gettext("Net")
      {nil, true} -> gettext("Moved between Accounts")
      {nil, false} -> gettext("Not moved between Accounts")
      {:in, nil} -> gettext("Money in")
      {:in, true} -> gettext("Money in, moved between Accounts")
      {:in, false} -> gettext("Money in from elsewhere")
      {:out, nil} -> gettext("Money out")
      {:out, true} -> gettext("Money out, moved between Accounts")
      {:out, false} -> gettext("Spent")
    end
  end

  attr :selection, :map, required: true
  attr :totals, :list, required: true

  @doc "What the Transactions of a selection come to."
  def sum(assigns) do
    ~H"""
    <p id="sum" class="balance">
      <.amount
        :for={total <- @totals}
        value={if @selection[:way], do: Map.fetch!(total, @selection.way).all, else: total.net}
        currency={total.currency}
        signed={@selection[:way] == nil}
      />
      <.amount
        :if={@totals == [] && @selection[:currency]}
        value={Decimal.new(0)}
        currency={@selection.currency}
      />
    </p>
    """
  end
end
