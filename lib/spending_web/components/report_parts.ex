defmodule SpendingWeb.ReportParts do
  @moduledoc "What a page draws of a `Spending.Report` besides its charts (`SpendingWeb.Chart`)."
  use SpendingWeb, :html
  alias Spending.Report
  alias SpendingWeb.{Chart, Net, Selection}

  @doc "Says that what only moved isn't in it."
  def without_transfers(assigns),
    do: ~H|<span class="quiet">{gettext("Without Transfers")}</span>|

  @doc "What the second bars are, if there are any."
  attr :report, Report, required: true

  def compared_with(assigns) do
    ~H"""
    <p :if={@report.before} class="legend">
      <span><i class="moved"></i>{Net.period(@report.before)}</span>
    </p>
    """
  end

  @doc "Rows of a report as bars, those of what was spent and of what came in apart."
  attr :out, :list, required: true
  attr :into, :list, required: true
  attr :report, Report, required: true

  def ways(assigns) do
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

  @doc "Net, in and out, each a link to what is behind it."
  attr :row, Report.Row, required: true
  attr :currency, :string, required: true
  attr :period, Date.Range, required: true
  attr :before, :boolean, default: false

  def sums(assigns) do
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
