defmodule SpendingWeb.ReportsLive do
  @moduledoc """
  Reports: money by month, Category and merchant, where it came from and went, and one
  period beside another. What one is about is a `SpendingWeb.ReportAddress` in the page's
  address, which the form changes, a saved report keeps and the exports share.
  """
  use SpendingWeb, :live_view
  alias Spending.{Account, Accounts, Categories, Money, Report, SavedFilter, SavedFilters}
  alias SpendingWeb.{Chart, Net, ReportAddress, Selection}

  # Merchants to show until more are asked for
  @step 12

  @impl true
  def mount(_params, _session, socket) do
    filters = SavedFilters.list(socket.assigns.current_user, :reports)

    {:ok, socket |> assign(page_title: gettext("Reports"), filters: filters, said: nil) |> load()}
  end

  defp load(socket) do
    user = socket.assigns.current_user
    assign(socket, accounts: Accounts.list(user), tags: Accounts.tags(user))
  end

  def refresh(socket) do
    changeset = ReportAddress.change(socket.assigns.address)
    asked = ReportAddress.read(socket.assigns.current_user, changeset)
    socket |> load() |> put_report(asked)
  end

  @impl true
  def handle_params(params, _uri, socket) do
    address = ReportAddress.address(params)
    changeset = ReportAddress.change(address)

    {:noreply,
     socket
     |> assign(address: address, said: nil, merchants_shown: @step)
     |> put_form(changeset)
     |> put_saved()
     |> put_report(ReportAddress.read(socket.assigns.current_user, changeset))}
  end

  @impl true
  def handle_event("change", %{"report" => params}, socket) do
    address = ReportAddress.address(params)
    changeset = ReportAddress.change(address)

    cond do
      # Days are asked for before they are there.
      not changeset.valid? -> {:noreply, put_form(socket, changeset)}
      address == socket.assigns.address -> {:noreply, put_form(socket, changeset)}
      true -> {:noreply, push_patch(socket, to: ~p"/reports?#{address}", replace: true)}
    end
  end

  def handle_event("more", _params, socket),
    do: {:noreply, update(socket, :merchants_shown, &(&1 + 100))}

  def handle_event("save", %{"saved" => params}, socket) do
    %{current_user: user, address: address} = socket.assigns

    case SavedFilters.save(user, :reports, address, params) do
      {:ok, _} -> {:noreply, socket |> put_filters() |> assign(said: gettext("Saved."))}
      {:error, changeset} -> {:noreply, assign(socket, :saved, saved_form(changeset))}
    end
  end

  def handle_event("delete", _params, socket) do
    %{current_user: user, open: open} = socket.assigns
    if open, do: SavedFilters.delete!(user, open.id)
    {:noreply, socket |> put_filters() |> assign(said: gettext("Deleted."))}
  end

  defp put_form(socket, changeset),
    do: assign(socket, :form, to_form(changeset, as: :report, id: "report"))

  defp put_filters(socket) do
    socket
    |> assign(:filters, SavedFilters.list(socket.assigns.current_user, :reports))
    |> put_saved()
  end

  # Which of the saved ones it is, or else a form to save it
  defp put_saved(socket) do
    %{filters: filters, address: address} = socket.assigns

    assign(socket,
      open: Enum.find(filters, &(SavedFilter.address(&1) == address)),
      saved: saved_form(SavedFilters.change())
    )
  end

  defp saved_form(changeset), do: to_form(changeset, as: :saved, id: "save-report")

  defp put_report(socket, asked) do
    user = socket.assigns.current_user
    chosen = &Selection.split(socket.assigns.address[&1])

    # Those there are to choose from, whichever merchants are chosen now
    merchants =
      if asked,
        do: Accounts.merchants(user, selection: Map.delete(asked.selection, :merchants)),
        else: []

    assign(socket,
      asked: asked,
      reports: if(asked, do: Report.list(user, asked.selection, asked.before), else: []),
      choices: [
        account:
          {gettext("Accounts"), for(a <- socket.assigns.accounts, do: {Account.label(a), a.id})},
        category:
          {gettext("Categories"),
           Categories.choices(user, chosen.("category")) ++
             if("none" in chosen.("category"), do: [{gettext("No Category"), "none"}], else: [])},
        merchant: {gettext("Merchants"), named(merchants, chosen.("merchant"))},
        tag: {gettext("Tags"), named(socket.assigns.tags, chosen.("tag"))}
      ]
    )
  end

  # Those chosen are on top, even if nothing has them now.
  defp named(names, chosen),
    do: for(name <- Enum.uniq_by(chosen ++ names, &String.downcase/1), do: {name, name})

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app page={:reports} title={gettext("Reports")}>
      <.panel title={gettext("What to report")} id="build">
        <nav :if={@filters != []} id="filters" class="filters" aria-label={gettext("Saved reports")}>
          <.button
            :for={filter <- @filters}
            patch={~p"/reports?#{SavedFilter.address(filter)}"}
            aria-current={@open && @open.id == filter.id && "true"}
          >
            {filter.name}
          </.button>
        </nav>
        <.form for={@form} class="report-form" phx-change="change" phx-submit="change">
          <.input
            field={@form[:period]}
            type="select"
            label={gettext("Period")}
            options={ReportAddress.periods()}
          />
          <.input
            :if={days?(@form[:period])}
            field={@form[:from]}
            type="date"
            label={gettext("From")}
          />
          <.input :if={days?(@form[:period])} field={@form[:to]} type="date" label={gettext("To")} />
          <.input
            field={@form[:compare]}
            type="select"
            label={gettext("Compare with")}
            options={ReportAddress.comparisons()}
          />
          <.input
            :if={days?(@form[:compare])}
            field={@form[:before_from]}
            type="date"
            label={gettext("Compare from")}
          />
          <.input
            :if={days?(@form[:compare])}
            field={@form[:before_to]}
            type="date"
            label={gettext("Compare to")}
          />
          <.several
            :for={{name, {label, options}} <- @choices}
            :if={options != []}
            field={@form[name]}
            label={label}
            options={options}
          />
        </.form>
        <div class="keep">
          <.form :if={!@open} for={@saved} phx-submit="save">
            <.input
              field={@saved[:name]}
              label={gettext("Name to save this report by")}
              maxlength="100"
              autocomplete="off"
            />
            <.button type="submit">{gettext("Save")}</.button>
          </.form>
          <.button :if={@open} phx-click="delete">{gettext("Delete this report")}</.button>
          <p role="status">{@said}</p>
          <div :if={@asked} class="actions" id="exports">
            <.button href={~p"/reports.csv?#{@address}"}>{gettext("Report as CSV")}</.button>
            <.button href={~p"/reports.pdf?#{@address}"}>{gettext("Report as PDF")}</.button>
            <.button href={transactions_csv(@asked)}>{gettext("Transactions as CSV")}</.button>
          </div>
        </div>
      </.panel>
      <.panel :if={@asked && @reports == []} title={Net.period(@asked.selection)}>
        <p>{gettext("There are no Transactions in it.")}</p>
      </.panel>
      <.report
        :for={report <- @reports}
        report={report}
        several={match?([_, _ | _], @reports)}
        shown={@merchants_shown}
      />
    </Layouts.app>
    """
  end

  defp days?(field), do: field.value == "days"

  defp transactions_csv(asked),
    do:
      String.replace_prefix(Selection.path(asked.selection), "/transactions", "/transactions.csv")

  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :options, :list, required: true

  # Any number of a list that opens. None chosen is all of them.
  defp several(assigns) do
    chosen = Selection.split(assigns.field.value)
    same = MapSet.new(chosen, &String.downcase/1)

    assigns =
      assign(assigns,
        count: length(chosen),
        options:
          for({text, value} <- assigns.options, do: {text, value, String.downcase(value) in same})
      )

    ~H"""
    <details id={@field.id} class="several" phx-mounted={JS.ignore_attributes("open")}>
      <summary>
        <span>{@label}</span>
        <b>{if @count == 0, do: gettext("All"), else: gettext("%{count} chosen", count: @count)}</b>
      </summary>
      <fieldset>
        <legend class="sr-only">{@label}</legend>
        <input type="hidden" name={@field.name <> "[]"} value="" />
        <label :for={{text, value, checked} <- @options}>
          <input type="checkbox" name={@field.name <> "[]"} value={value} checked={checked} />
          <span>{text}</span>
        </label>
      </fieldset>
    </details>
    """
  end

  attr :report, Report, required: true
  attr :several, :boolean, required: true, doc: "whether there is one in another currency"
  attr :shown, :integer, required: true

  defp report(%{report: report} = assigns) do
    {out, into} = Enum.split_with(report.merchants, &(Report.way(&1) == :out))

    assigns =
      assign(assigns,
        id: Base.url_encode64(report.currency, padding: false),
        merchants: Enum.take(out, assigns.shown),
        merchants_in: into |> Enum.reverse() |> Enum.take(assigns.shown),
        more: length(out) > assigns.shown or length(into) > assigns.shown,
        categories: Enum.group_by(report.categories, &Report.way/1)
      )

    ~H"""
    <section class="report" data-currency={@report.currency} aria-label={Money.name(@report.currency)}>
      <.panel title={title(gettext("By month"), @report, @several)} class="by-month">
        <:aside><b class="period">{Net.period(@report.period)}</b></:aside>
        <div class="compared">
          <.sums row={@report.total} currency={@report.currency} period={@report.period} />
          <.sums
            :if={@report.before}
            row={%{@report.total | now: @report.total.before}}
            currency={@report.currency}
            period={@report.before}
            before
          />
        </div>
        <Chart.months
          id={"months-#{@id}"}
          title={gettext("Money in and out by month")}
          months={@report.months}
          currency={@report.currency}
        />
      </.panel>
      <.panel
        :if={@report.categories != []}
        title={title(gettext("Money flow"), @report, @several)}
        class="money-flow"
      >
        <:aside><.without_transfers /></:aside>
        <Chart.flow
          id={"flow-#{@id}"}
          title={gettext("Where money came from and where it went")}
          report={@report}
        />
      </.panel>
      <div class="side-by-side">
        <.panel
          :if={@report.categories != []}
          title={title(gettext("By Category"), @report, @several)}
          class="by-category"
        >
          <:aside><.without_transfers /></:aside>
          <.compared_with report={@report} />
          <.ways
            out={@categories[:out] || []}
            into={Enum.reverse(@categories[:in] || [])}
            report={@report}
          />
        </.panel>
        <.panel
          :if={@report.merchants != []}
          title={title(gettext("By merchant"), @report, @several)}
          class="by-merchant"
        >
          <:aside><.without_transfers /></:aside>
          <.compared_with report={@report} />
          <.ways out={@merchants} into={@merchants_in} report={@report} />
          <.button :if={@more} phx-click="more">{gettext("Show more")}</.button>
        </.panel>
      </div>
    </section>
    """
  end

  defp title(title, _, false), do: title

  defp title(title, report, true),
    do: gettext("%{title} in %{currency}", title: title, currency: Money.name(report.currency))

  defp without_transfers(assigns),
    do: ~H|<span class="quiet">{gettext("Without Transfers")}</span>|

  attr :report, Report, required: true

  defp compared_with(assigns) do
    ~H"""
    <p :if={@report.before} class="legend">
      <span><i class="moved"></i>{Net.period(@report.before)}</span>
    </p>
    """
  end

  attr :out, :list, required: true
  attr :into, :list, required: true
  attr :report, Report, required: true

  defp ways(assigns) do
    ~H"""
    <div
      :for={{way, name, rows} <- [{:out, gettext("Spent"), @out}, {:in, gettext("Money in"), @into}]}
      :if={rows != []}
      data-way={way}
    >
      <h3>{name}</h3>
      <Chart.bars rows={rows} way={way} currency={@report.currency} before={@report.before} />
    </div>
    """
  end

  attr :row, Report.Row, required: true
  attr :currency, :string, required: true
  attr :period, Date.Range, required: true
  attr :before, :boolean, default: false

  defp sums(assigns) do
    assigns =
      assign(assigns, :selection, %{assigns.row.selection | period: assigns.period})

    ~H"""
    <dl class={["sums", @before && "before"]}>
      <div :if={@before} class="period">
        <dt>{gettext("Before")}</dt>
        <dd>{Net.period(@period)}</dd>
      </div>
      <div :for={
        {name, value, selection} <- [
          {gettext("Net"), @row.now.net, @selection},
          {gettext("In"), @row.now.in.all, Map.put(@selection, :way, :in)},
          {gettext("Out"), @row.now.out.all, Map.put(@selection, :way, :out)}
        ]
      }>
        <dt>{name}</dt>
        <dd>
          <.link navigate={Selection.path(selection)}><.amount value={value} currency={@currency} /></.link>
        </dd>
      </div>
    </dl>
    """
  end
end
