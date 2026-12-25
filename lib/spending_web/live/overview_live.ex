defmodule SpendingWeb.OverviewLive do
  @moduledoc """
  The page the App opens on, led by Left to Spend. Its sections are in the order that the
  User chose (`Spending.Overview`). The month in the address is that of the circle, the
  Categories and Net; all else is as it is now. The circle and the Categories are in one
  currency, which the address says too where there are several.
  """
  use SpendingWeb, :live_view

  alias Spending.{
    Account,
    Accounts,
    Alerts,
    Budgets,
    Category,
    LeftToSpend,
    Locale,
    Money,
    NetWorth,
    Overview,
    Recurring,
    Repo,
    Totals,
    Transaction
  }

  alias SpendingWeb.{Bubbles, MonthCircle, Net, Selection}

  @latest 5
  # How many limits of a Budget there is room for
  @limits 4
  # The others are narrower, and stand next to each other in up to three columns.
  @wide ~w(month categories coming_up)a

  @impl true
  def mount(_params, _session, socket) do
    if connected?(socket), do: Alerts.subscribe(socket.assigns.current_user)

    {:ok,
     assign(socket,
       page_title: gettext("Overview"),
       loaded: false,
       arranging: false,
       sum: false,
       said: nil
     )}
  end

  def refresh(socket), do: load(socket)

  @impl true
  def handle_params(params, _uri, socket) do
    socket = assign(socket, :params, Map.take(params, ["month", "currency"]))
    {:noreply, if(socket.assigns.loaded, do: put_month(socket), else: load(socket))}
  end

  @impl true
  def handle_info(:alerts_checked, socket),
    do: {:noreply, assign(socket, :alerts, Alerts.check(socket.assigns.current_user))}

  @impl true
  def handle_event("sum", _params, socket), do: {:noreply, update(socket, :sum, &(not &1))}

  def handle_event("arrange", _params, socket),
    do: {:noreply, socket |> update(:arranging, &(not &1)) |> assign(:said, nil)}

  def handle_event("move", %{"section" => name, "way" => way}, socket) when way in ~w(up down) do
    change(socket, name, fn user, section ->
      at = Enum.find_index(Overview.sections(user), fn {s, _} -> s == section end)
      Overview.place!(user, section, if(way == "up", do: at - 1, else: at + 1))
    end)
  end

  def handle_event("place", %{"section" => name, "to" => to}, socket) when is_integer(to),
    do: change(socket, name, &Overview.place!(&1, &2, to))

  def handle_event("show", %{"section" => name} = params, socket),
    do: change(socket, name, &Overview.show!(&1, &2, params["shown"] == "true"))

  def handle_event("reset", _params, socket) do
    user = Overview.reset!(socket.assigns.current_user)

    {:noreply,
     assign(socket, current_user: user, said: gettext("Every section is back in its place."))}
  end

  defp change(socket, name, change) do
    if section = Overview.read(name) do
      user = change.(socket.assigns.current_user, section)
      sections = Overview.sections(user)
      at = Enum.find_index(sections, fn {s, _} -> s == section end)

      said =
        if elem(Enum.at(sections, at), 1),
          do:
            gettext("%{section} is number %{place} of %{count}.",
              section: name(section),
              place: at + 1,
              count: length(sections)
            ),
          else: gettext("%{section} is hidden.", section: name(section))

      {:noreply, assign(socket, current_user: user, said: said)}
    else
      {:noreply, socket}
    end
  end

  defp load(socket) do
    user = socket.assigns.current_user
    accounts = Accounts.list(user)
    socket = assign(socket, loaded: true, accounts: accounts)

    told = fn ->
      plans = Recurring.list(user)
      {plans, Alerts.check(user, plans)}
    end

    if accounts == [] do
      {plans, alerts} = told.()
      assign(socket, plans: plans, alerts: alerts)
    else
      # With years of Transactions, each of these takes a while.
      [{plans, alerts}, month, now] =
        Repo.together([told, fn -> of_month(socket) end, fn -> now(user) end])

      socket
      |> assign(now)
      |> assign(
        plans: plans,
        alerts: alerts,
        today: SpendingWeb.Today.date(socket),
        net_worth: NetWorth.now(user, accounts),
        unsure: Enum.count(accounts, &(Account.to_review(&1) != []))
      )
      |> put_month(month)
    end
  end

  # What is the same in every month
  defp now(user) do
    {latest, _} = Accounts.list_transactions(user, @latest)
    %{latest: latest, to_review: Accounts.count_to_review(user), budgets: Budgets.list(user)}
  end

  defp put_month(%{assigns: %{accounts: []}} = socket), do: socket
  defp put_month(socket), do: put_month(socket, of_month(socket))

  # The month's Net, and what each Category took in it, by currency
  defp of_month(socket) do
    net = Net.load(socket, socket.assigns.params).assigns.net
    {net, by_category(socket.assigns.current_user, Map.put(net.selection, :moved, false))}
  end

  defp put_month(socket, {net, by_category}) do
    %{current_user: user, accounts: accounts, plans: plans, params: params} = socket.assigns
    %{selection: %{period: month} = selection, totals: totals} = net
    left = LeftToSpend.list(user, month, accounts, plans, totals)

    counted = for account <- accounts, account.counted, do: account.currency
    currencies = Enum.uniq(counted ++ Enum.map(left, & &1.currency))

    currency =
      if params["currency"] in currencies, do: params["currency"], else: List.first(currencies)

    assign(socket,
      net: net,
      left: left,
      currencies: currencies,
      currency: currency,
      plan: Enum.find(left, &(&1.currency == currency)),
      spent: %{
        # Every currency has its own places.
        selection: Map.merge(selection, %{currency: currency, moved: false}),
        all: Enum.find(totals, &(&1.currency == currency)),
        by_category: by_category[currency] || []
      }
    )
  end

  # What each Category took, the most first. What came back is taken off it.
  defp by_category(user, selection) do
    categories = Map.new(Repo.all(Category), &{&1.id, &1})

    for {id, totals} <- Totals.by(user, selection, :category),
        spent = if(id, do: Decimal.negate(totals.net), else: totals.out.all),
        Decimal.positive?(spent) do
      {totals.currency, {categories[id], spent}}
    end
    |> Enum.sort_by(fn {_, {_, spent}} -> spent end, {:desc, Decimal})
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  defp name(:month), do: gettext("Left to spend")
  defp name(:categories), do: gettext("Where it went")
  defp name(:coming_up), do: gettext("Coming up")
  defp name(:alerts), do: gettext("Alerts and To Review")
  defp name(:budgets), do: gettext("Your Budgets")
  defp name(:net), do: gettext("Net")
  defp name(:latest), do: gettext("Latest")
  defp name(:accounts), do: gettext("Accounts")

  # The sections as rows of columns, each with one or several under each other
  defp rows(user) do
    shown = for {section, true} <- Overview.sections(user), do: section

    shown
    |> Enum.chunk_by(&kind/1)
    |> Enum.map(fn [first | _] = sections -> {kind(first), columns(kind(first), sections)} end)
  end

  defp kind(:alerts), do: :strip
  defp kind(section), do: if(section in @wide, do: :wide, else: :narrow)

  # The circle is as high as two others.
  defp columns(:wide, sections) do
    case {sections, sections -- [:month]} do
      {[:month | _], [_ | _] = others} -> [[:month], others]
      {[_, _, _], others} -> [others, [:month]]
      _ -> Enum.map(sections, &[&1])
    end
  end

  # Net has room under the Budgets.
  defp columns(:narrow, sections) do
    sections
    |> Enum.chunk_while(
      nil,
      fn
        :net, :budgets -> {:cont, [:budgets, :net], nil}
        section, nil -> {:cont, section}
        section, before -> {:cont, [before], section}
      end,
      fn
        nil -> {:cont, nil}
        last -> {:cont, [last], nil}
      end
    )
  end

  defp columns(:strip, _), do: [[:alerts]]

  defp address(params, changes) do
    case params |> Map.merge(changes) |> Enum.reject(fn {_, v} -> v == nil end) do
      [] -> ~p"/"
      params -> ~p"/?#{params}"
    end
  end

  @impl true
  def render(%{accounts: []} = assigns) do
    ~H"""
    <Layouts.app page={:overview} title={gettext("Overview")}>
      <SpendingWeb.Alerts.strip alerts={@alerts} />
      <.panel
        title={gettext("Hello, %{name}", name: @current_user.username)}
        class="form"
        id="welcome"
      >
        <p>
          {gettext("There is no money to show yet.")}
          {gettext(
            "Connect your banks, and this page shows what you can still spend this month, where your money went and what is coming up."
          )}
        </p>
        <p>
          {gettext(
            "Spending reads your banks through SimpleFIN, which can't move money and charges a small fee of its own."
          )}
        </p>
        <ol class="steps">
          <li>{gettext("Sign in at SimpleFIN, and add your banks there.")}</li>
          <li>{gettext("Make a setup token there, and copy it.")}</li>
          <li>{gettext("Paste it here, under Connect SimpleFIN.")}</li>
        </ol>
        <div class="actions">
          <.button navigate={~p"/connections"}>{gettext("Connect SimpleFIN")}</.button>
          <.button navigate={~p"/accounts/new"} data-shortcut="a">{gettext("Add an Account")}</.button>
        </div>
        <p class="quiet">
          {gettext("An Account that you add yourself is one to keep by hand, such as for cash.")}
        </p>
      </.panel>
    </Layouts.app>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :rows, rows(assigns.current_user))

    ~H"""
    <Layouts.app page={:overview} title={gettext("Overview")}>
      <div class="overview-bar">
        <p>{gettext("Hello, %{name}", name: @current_user.username)}</p>
        <nav
          :if={match?([_, _ | _], @currencies)}
          class="filters"
          id="currencies"
          aria-label={gettext("Currencies")}
        >
          <.button
            :for={currency <- @currencies}
            patch={address(@params, %{"currency" => currency})}
            aria-current={currency == @currency && "true"}
          >
            {in_currency(@left, currency)}
          </.button>
        </nav>
        <Net.months net={@net} path={&address(@params, %{"month" => to_string(&1)})} />
        <.button phx-click="arrange" id="arrange" aria-expanded={to_string(@arranging)}>
          {gettext("Arrange")}
        </.button>
      </div>
      <.arrange :if={@arranging} sections={Overview.sections(@current_user)} said={@said} />
      <p :if={@rows == []}>{gettext("You hid every section. Arrange shows them again.")}</p>
      <div :for={{kind, columns} <- @rows} class={["overview-row", kind, "of-#{length(columns)}"]}>
        <div :for={sections <- columns} class={["column", kind == :narrow && "panel"]}>
          <.part :for={section <- sections} section={section} {assigns} />
        </div>
      </div>
    </Layouts.app>
    """
  end

  defp in_currency(left, currency) do
    case Enum.find(left, &(&1.currency == currency)) do
      nil ->
        Money.name(currency)

      %{left: amount} = plan ->
        values = [currency: Money.name(currency), amount: MonthCircle.middle(plan)]

        if Decimal.negative?(amount),
          do: gettext("%{currency}: %{amount} over", values),
          else: gettext("%{currency}: %{amount} left", values)
    end
  end

  attr :sections, :list, required: true
  attr :said, :string, required: true

  defp arrange(assigns) do
    ~H"""
    <.panel title={gettext("Arrange")} id="arrange-panel">
      <:aside>
        <.button phx-click="reset">{gettext("Put everything back")}</.button>
      </:aside>
      <p>{gettext("Drag a section to its place, or move it with its buttons.")}</p>
      <ol class="arrange" id="sections" phx-hook=".Arrange">
        <li
          :for={{{section, shown}, n} <- Enum.with_index(@sections, 1)}
          :key={section}
          id={"section-#{section}"}
          data-section={section}
          draggable="true"
          class={!shown && "hidden-section"}
        >
          <.icon name="drag" />
          <span class="name">{name(section)}</span>
          <.button
            :for={
              {way, text, label, last} <- [
                {"up", gettext("Up"), gettext("Move %{name} up", name: name(section)), 1},
                {"down", gettext("Down"), gettext("Move %{name} down", name: name(section)),
                 length(@sections)}
              ]
            }
            id={"#{way}-#{section}"}
            phx-click="move"
            phx-value-section={section}
            phx-value-way={way}
            disabled={n == last}
            aria-label={label}
          >
            {text}
          </.button>
          <.button
            id={"show-#{section}"}
            phx-click="show"
            phx-value-section={section}
            phx-value-shown={to_string(!shown)}
            aria-label={
              if shown,
                do: gettext("Hide %{name}", name: name(section)),
                else: gettext("Show %{name}", name: name(section))
            }
          >
            {if shown, do: gettext("Hide"), else: gettext("Show")}
          </.button>
        </li>
      </ol>
      <p role="status">{@said}</p>
    </.panel>
    <script :type={Phoenix.LiveView.ColocatedHook} name=".Arrange">
      export default {
        mounted() {
          let dragged = null
          const rowOf = event => event.target.closest("li")
          const mark = row => {
            for (const li of this.el.children) li.classList.toggle("drop-here", li === row)
          }
          this.el.addEventListener("dragstart", event => {
            dragged = rowOf(event)
            event.dataTransfer.effectAllowed = "move"
            event.dataTransfer.setData("text/plain", dragged.dataset.section)
          })
          this.el.addEventListener("dragover", event => {
            if (!dragged) return
            event.preventDefault()
            const row = rowOf(event)
            mark(row === dragged ? null : row)
          })
          this.el.addEventListener("drop", event => {
            if (!dragged) return
            event.preventDefault()
            const row = rowOf(event)
            if (row && row !== dragged) {
              const to = [...this.el.children].indexOf(row)
              this.pushEvent("place", {section: dragged.dataset.section, to})
            }
          })
          this.el.addEventListener("dragend", () => {
            dragged = null
            mark(null)
          })
          // Which button has the focus, as moving its row takes it away
          this.el.addEventListener("click", event => {
            this.used = event.target.closest("button")?.id
          })
        },
        updated() {
          const used = this.used && document.getElementById(this.used)
          this.used = null
          if (!used) return
          // At either end, only the other way is left.
          const next = used.disabled
            ? used.parentElement.querySelector("button[phx-click=move]:not(:disabled)")
            : used
          next?.focus()
        },
      }
    </script>
    """
  end

  # One section. All have every assign of the page.
  defp part(%{section: :month} = assigns) do
    ~H"""
    <section id="month" class="month">
      <h2 class="sr-only">{name(:month)}</h2>
      <MonthCircle.month_circle :if={@plan} plan={@plan} bills={@plans} today={@today} open={@sum} />
      <p :if={!@plan && @currency}>{gettext("This month hasn't begun yet.")}</p>
      <p :if={!@currency}>
        {gettext("None of the Accounts you see is in your own totals.")}
      </p>
    </section>
    """
  end

  defp part(%{section: :categories} = assigns) do
    ~H"""
    <.panel title={name(:categories)} id="where">
      <:aside>
        <.link
          :if={@spent.all}
          class="behind"
          navigate={Selection.path(Map.put(@spent.selection, :way, :out))}
        >
          {gettext("%{amount} spent", amount: Money.format(@spent.all.out.rest, @currency))}
        </.link>
      </:aside>
      <p :if={@spent.by_category == []}>{gettext("Nothing was spent in this month.")}</p>
      <Bubbles.bubbles
        :if={@spent.by_category != []}
        spent={@spent.by_category}
        selection={@spent.selection}
      />
    </.panel>
    """
  end

  defp part(%{section: :coming_up} = assigns) do
    ~H"""
    <.panel title={name(:coming_up)} id="coming">
      <:aside>
        <span :if={@plans != []} class="quiet">{taken_out(@plan)}</span>
      </:aside>
      <p :if={@plans == []}>
        {gettext("Bills and paychecks show up here by themselves once they came a few times.")}
      </p>
      <SpendingWeb.Recurring.coming_up :if={@plans != []} plans={@plans} today={@today} />
    </.panel>
    """
  end

  defp part(%{section: :alerts} = assigns) do
    ~H"""
    <div :if={@alerts != [] || @to_review + @unsure > 0} class="overview-strip">
      <SpendingWeb.Alerts.strip alerts={@alerts} />
      <.link :if={@to_review + @unsure > 0} navigate={~p"/review"} class="alert-strip" id="to-review">
        <span :if={@to_review > 0}>
          {ngettext("1 Transaction To Review", "%{count} Transactions To Review", @to_review)}
        </span>
        <span :if={@unsure > 0}>
          {ngettext("1 Account To Review", "%{count} Accounts To Review", @unsure)}
        </span>
      </.link>
    </div>
    """
  end

  defp part(%{section: :budgets} = assigns) do
    assigns = assign(assigns, :limits, @limits)

    ~H"""
    <.within title={name(:budgets)} id="budgets">
      <:aside><.link class="behind" navigate={~p"/budgets"}>{gettext("All of them")}</.link></:aside>
      <p :if={@budgets == []}>
        {gettext("You have no Budgets yet.")}
        <.link navigate={~p"/budgets/new"}>{gettext("Add a Budget")}</.link>
      </p>
      <div :for={plan <- @budgets}>
        <h3 :if={length(@budgets) > 1}>{plan.budget.name}</h3>
        <SpendingWeb.Budget.limits plan={plan} most={@limits} />
      </div>
    </.within>
    """
  end

  defp part(%{section: :net} = assigns) do
    ~H"""
    <.within title={name(:net)} id="net">
      <Net.totals net={@net} />
    </.within>
    """
  end

  defp part(%{section: :latest} = assigns) do
    ~H"""
    <.within title={name(:latest)} id="latest">
      <:aside>
        <.link class="behind" navigate={~p"/transactions"}>{gettext("All of them")}</.link>
      </:aside>
      <p :if={@latest == []}>{gettext("There are no Transactions yet.")}</p>
      <ul class="rows">
        <li :for={transaction <- @latest} :key={transaction.id} id={"latest-#{transaction.id}"}>
          <.link navigate={~p"/transactions/#{transaction}"}>
            <.sign transaction={transaction} />
            <span>
              <b>{Transaction.name(transaction)}</b>
              <small>{Enum.join(about(transaction), ", ")}</small>
            </span>
            <.amount value={transaction.amount} currency={transaction.account.currency} signed />
          </.link>
        </li>
      </ul>
    </.within>
    """
  end

  defp part(%{section: :accounts} = assigns) do
    ~H"""
    <.within title={name(:accounts)} id="balances">
      <div class="overview-cards">
        <.account_cards accounts={@accounts} />
        <.link :for={{currency, amount} <- @net_worth} navigate={~p"/net-worth"} class="net-worth">
          <span>{gettext("Net Worth")}</span>
          <.amount value={amount} currency={currency} />
        </.link>
      </div>
      <div class="actions">
        <.button navigate={~p"/connections"}>{gettext("Connect SimpleFIN")}</.button>
        <.button navigate={~p"/accounts/new"}>{gettext("Add an Account")}</.button>
      </div>
    </.within>
    """
  end

  attr :title, :string, required: true
  attr :id, :string, required: true
  slot :aside
  slot :inner_block, required: true

  # A panel's title and what is in it, for a panel that several share
  defp within(assigns) do
    ~H"""
    <section id={@id}>
      <header>
        <h2>{@title}</h2>
        {render_slot(@aside)}
      </header>
      {render_slot(@inner_block)}
    </section>
    """
  end

  attr :transaction, Transaction, required: true

  defp sign(assigns) do
    {icon, color} =
      case {assigns.transaction.transfer, Transaction.category(assigns.transaction)} do
        {nil, nil} -> {"dots", nil}
        {nil, category} -> {category.icon, category.color}
        _ -> {"moved", nil}
      end

    assigns = assign(assigns, icon: icon, color: color)

    ~H"""
    <span class="sign" style={@color && "background: var(--c#{@color}); color: var(--cink)"}>
      <.icon name={@icon} size={20} />
    </span>
    """
  end

  # The Category's name goes with its color and icon.
  defp about(transaction) do
    category = Transaction.category(transaction)

    [
      Locale.short_day(transaction.date),
      cond do
        transaction.transfer -> gettext("Moved")
        category -> Category.name(category)
        true -> nil
      end,
      if(transaction.pending, do: gettext("Pending")),
      if(Transaction.to_review(transaction) != [], do: gettext("To Review")),
      if(Transaction.hidden(transaction), do: gettext("Hidden"))
    ]
    |> Enum.filter(& &1)
  end

  # Says that the bills on the path aren't in what is left.
  defp taken_out(%{ended: false} = plan) do
    last = Locale.short_day(plan.month.last)

    cond do
      Decimal.equal?(plan.bills, 0) ->
        nil

      Decimal.negative?(plan.left) ->
        gettext("Bills up to %{day} are already counted", day: last)

      true ->
        gettext("Already taken out of your %{amount}, up to %{day}",
          amount: MonthCircle.middle(plan),
          day: last
        )
    end
  end

  defp taken_out(_), do: nil
end
