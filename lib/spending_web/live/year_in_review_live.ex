defmodule SpendingWeb.YearInReviewLive do
  @moduledoc """
  A year (`Spending.YearInReview`) beside the one before, and how long money stayed with
  the User until it was spent (`Spending.AgeOfMoney`). The year is in the page's address.
  """
  use SpendingWeb, :live_view
  import SpendingWeb.ReportParts
  alias Spending.{Account, AgeOfMoney, Money, Report, YearInReview}
  alias SpendingWeb.{Chart, Net, ReportPDF, Selection, Today}

  # Merchants to show. The full report has them all.
  @most 8

  @impl true
  def mount(_params, _session, socket) do
    {:ok, socket |> assign(:page_title, gettext("Year in review")) |> load_ages()}
  end

  def refresh(socket), do: socket |> load_ages() |> load_review()

  defp load_ages(socket) do
    ages = Map.new(AgeOfMoney.list(socket.assigns.current_user), &{&1.currency, &1})
    assign(socket, :ages, ages)
  end

  @impl true
  def handle_params(params, _uri, socket),
    do: {:noreply, socket |> assign(:asked, params["year"]) |> load_review()}

  defp load_review(socket) do
    %{current_user: user, asked: asked} = socket.assigns
    this_year = Today.date(socket).year
    review = YearInReview.get(user, year(asked, this_year))
    assign(socket, this_year: this_year, review: review)
  end

  # nil for the last one there is something in
  defp year(text, this_year) when is_binary(text) do
    case Integer.parse(text) do
      {year, ""} when year in 1900..this_year//1 -> year
      _ -> nil
    end
  end

  defp year(_, _), do: nil

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :address, address(assigns.review))

    ~H"""
    <Layouts.app page={:year} title={gettext("Year in review")}>
      <.panel title={gettext("Year in review")} id="year">
        <:aside>
          <nav class="months" aria-label={gettext("Years")}>
            <.button
              :if={@review.year > @review.first}
              patch={~p"/year-in-review?#{[year: @review.year - 1]}"}
              data-shortcut="p"
            >
              {gettext("Year before")}
            </.button>
            <b aria-live="polite">{@review.year}</b>
            <.button
              :if={@review.year < @this_year}
              patch={~p"/year-in-review?#{[year: @review.year + 1]}"}
              data-shortcut="n"
            >
              {gettext("Year after")}
            </.button>
          </nav>
        </:aside>
        <p id="days">{about(@review)}</p>
        <p :if={@review.reports == []}>{gettext("There are no Transactions in it.")}</p>
        <div :if={@review.reports != []} class="actions">
          <.button navigate={~p"/reports?#{@address}"}>{gettext("See the full report")}</.button>
          <.button href={~p"/reports.pdf?#{@address}"}>{gettext("Report as PDF")}</.button>
        </div>
        <p :if={ReportPDF.boxes?(Enum.map(@review.reports, & &1.report))} class="pdf-letters">
          {gettext(
            "The PDF has only the letters of Latin alphabets, and shows empty boxes for others. The full report has CSV files with them all."
          )}
        </p>
      </.panel>
      <.year
        :for={one <- @review.reports}
        one={one}
        review={@review}
        age={@ages[one.report.currency]}
        several={match?([_, _ | _], @review.reports)}
      />
    </Layouts.app>
    """
  end

  defp about(review) do
    case {review.running, compared?(review)} do
      {false, false} ->
        Net.period(review.period)

      {false, true} ->
        gettext("%{period}, compared with %{year}",
          period: Net.period(review.period),
          year: to_string(review.year - 1)
        )

      {true, false} ->
        gettext("%{period}, as the year is still running", period: Net.period(review.period))

      {true, true} ->
        gettext("%{period}, compared with the same days of %{year}",
          period: Net.period(review.period),
          year: to_string(review.year - 1)
        )
    end
  end

  defp compared?(review), do: Enum.any?(review.reports, & &1.report.before)

  # The same as a report, for `SpendingWeb.ReportAddress`
  defp address(%{period: period, before: before} = review) do
    compared = [compare: "days", before_from: before.first, before_to: before.last]
    days = [from: period.first, to: period.last] ++ if(compared?(review), do: compared, else: [])
    [period: "days"] ++ for {name, value} <- days, do: {name, to_string(value)}
  end

  attr :one, YearInReview.Of, required: true
  attr :review, YearInReview, required: true
  attr :age, :any, required: true, doc: "nil without an Account that money is spent from"
  attr :several, :boolean, required: true, doc: "whether there is one in another currency"

  defp year(%{one: %{report: report}} = assigns) do
    ways = &Enum.split_with(&1, fn row -> Report.way(row) == :out end)
    {out, into} = ways.(report.categories)
    {merchants, merchants_in} = ways.(report.merchants)

    assigns =
      assign(assigns,
        report: report,
        id: Base.url_encode64(report.currency, padding: false),
        out: out,
        into: Enum.reverse(into),
        merchants: Enum.take(merchants, @most),
        merchants_in: merchants_in |> Enum.reverse() |> Enum.take(@most)
      )

    ~H"""
    <section class="report" data-currency={@report.currency} aria-label={Money.name(@report.currency)}>
      <.panel title={title(to_string(@review.year), @report, @several)} class="by-month">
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
        <p :if={!@report.before} class="nothing-before">
          {if @review.running,
            do:
              gettext("There is nothing from the same days of %{year} to compare with.",
                year: to_string(@review.year - 1)
              ),
            else:
              gettext("There is nothing from %{year} to compare with.",
                year: to_string(@review.year - 1)
              )}
        </p>
        <p :if={@one.since} class="since">
          {gettext("Your Transactions only start on %{day}, so %{year} isn't complete.",
            day: day(@one.since),
            year: to_string(@one.since.year)
          )}
        </p>
        <.highlights one={@one} report={@report} />
        <Chart.months
          id={"months-#{@id}"}
          title={gettext("Money in and out by month")}
          months={@report.months}
          currency={@report.currency}
        />
      </.panel>
      <.age age={@age} review={@review} title={title(gettext("Age of Money"), @report, @several)} />
      <div class="side-by-side">
        <.panel
          :if={@report.categories != []}
          title={title(gettext("By Category"), @report, @several)}
          class="by-category"
        >
          <:aside><.without_transfers /></:aside>
          <.compared_with report={@report} />
          <.ways out={@out} into={@into} report={@report} />
        </.panel>
        <.panel
          :if={@report.merchants != []}
          title={title(gettext("Top merchants"), @report, @several)}
          class="by-merchant"
        >
          <:aside><.without_transfers /></:aside>
          <.compared_with report={@report} />
          <.ways out={@merchants} into={@merchants_in} report={@report} />
        </.panel>
      </div>
    </section>
    """
  end

  attr :one, YearInReview.Of, required: true
  attr :report, Report, required: true

  defp highlights(assigns) do
    ~H"""
    <dl class="highlights">
      <div data-highlight="spent">
        <dt>{gettext("Spent, without Transfers")}</dt>
        <dd>
          <.link navigate={Selection.path(Map.put(@report.rest.selection, :way, :out))}>
            <.amount value={@report.rest.now.out.all} currency={@report.currency} />
          </.link>
        </dd>
        <dd :if={@report.before} class="how-much">{than_before(@report)}</dd>
      </div>
      <div :if={@one.month} data-highlight="month">
        <dt>{gettext("Most spent in a month")}</dt>
        <dd>
          <.link navigate={
            Selection.path(Map.merge(@one.month.selection, %{way: :out, moved: false}))
          }>
            <.amount value={@one.month.now.out.rest} currency={@report.currency} />
          </.link>
        </dd>
        <dd class="how-much">{Net.period(@one.month.name)}</dd>
      </div>
      <div
        :for={
          {what, name, row} <- [
            {"more", gettext("Went up the most"), @one.more},
            {"less", gettext("Went down the most"), @one.less}
          ]
        }
        :if={row}
        data-highlight={what}
      >
        <dt>{name}</dt>
        <dd>
          <.link navigate={Selection.path(row.selection)}>
            <.category :if={row.category} category={row.category} />
            <Chart.no_category :if={!row.category} />
          </.link>
        </dd>
        <dd class="how-much">{difference(Decimal.negate(Report.change(row)), @report.currency)}</dd>
      </div>
    </dl>
    """
  end

  defp than_before(%{rest: rest} = report),
    do: difference(Decimal.sub(rest.now.out.all, rest.before.out.all), report.currency)

  # Of what was spent, in words
  defp difference(more, currency) do
    amount = Money.format(Decimal.abs(more), currency)

    case Decimal.compare(more, 0) do
      :gt -> gettext("%{amount} more than before", amount: amount)
      :lt -> gettext("%{amount} less than before", amount: amount)
      :eq -> gettext("the same as before")
    end
  end

  attr :age, :any, required: true
  attr :review, YearInReview, required: true
  attr :title, :string, required: true

  defp age(%{age: nil} = assigns), do: ~H""

  defp age(%{age: age, review: review} = assigns) do
    assigns =
      assign(assigns,
        now: AgeOfMoney.on(age, review.period.last),
        before: AgeOfMoney.on(age, review.before.last),
        days: AgeOfMoney.days()
      )

    ~H"""
    <.panel title={@title} class="age">
      <:aside><b class="period">{day(@review.period.last)}</b></:aside>
      <p :if={@now} class="balance"><b class="amount">{age_text(@now)}</b></p>
      <p :if={@now}>
        {gettext(
          "The money you spent in the %{days} days up to then had been with you for that long, on average.",
          days: @days
        )}
      </p>
      <p :if={!@now}>
        {gettext(
          "There is none for this day. It takes %{days} days of Transactions, with something spent in them.",
          days: @days
        )}
      </p>
      <p :if={@now && @before} class="before">
        {gettext("A year earlier, on %{day}: %{age}",
          day: day(@review.before.last),
          age: age_text(@before)
        )}
      </p>
      <h3>{gettext("How it is worked out")}</h3>
      <ul class="how">
        <li>
          {gettext(
            "The money that came in first is spent first. Say $100 comes in on May 1 and you spend it on May 21: that money was 20 days old."
          )}
        </li>
        <li>
          {gettext(
            "The age is the average of everything spent in %{days} days. A large amount counts for more than a small one.",
            days: @days
          )}
        </li>
        <li>
          {gettext("What you spend before the money for it comes in, as with a card, is 0 days old.")}
        </li>
        <li>
          {gettext(
            "What you had before your first Transaction counts as if it came on that day, %{day}. While some of it is being spent, the age is \"at least\" that.",
            day: day(@age.since)
          )}
        </li>
        <li>
          {gettext(
            "It counts these Accounts: %{accounts}. Moving money between them changes nothing. Loans and investments are left out, so money moved there counts as spent.",
            accounts: Enum.map_join(@age.accounts, ", ", &Account.label/1)
          )}
        </li>
      </ul>
      <p>{gettext("A higher age means that you live on money from longer ago.")}</p>
    </.panel>
    """
  end

  defp age_text(%{days: days, least: least}) do
    text = ngettext("1 day", "%{count} days", days)
    if least, do: gettext("At least %{days}", days: text), else: text
  end

  defp title(title, _, false), do: title

  defp title(title, report, true),
    do: gettext("%{title} in %{currency}", title: title, currency: Money.name(report.currency))
end
