defmodule SpendingWeb.ReceiptsComponent do
  @moduledoc """
  On the page of one `transaction` of the User's own: its receipts, to open, add and take
  away. A file is added as soon as it is chosen. For others, `receipt/1` draws one.
  """
  use SpendingWeb, :live_component
  alias Spending.{Receipt, Receipts}

  @most 5

  @impl true
  def mount(socket) do
    {:ok,
     socket
     |> assign(:problem, nil)
     |> allow_upload(:receipt,
       # Only what a browser offers. What a file really is, `Receipts.add/3` finds out.
       accept: ~w(.jpg .jpeg .png .webp .pdf),
       max_entries: @most,
       max_file_size: Receipts.max_bytes(),
       auto_upload: true,
       progress: &progress/3
     )}
  end

  @impl true
  def update(assigns, socket), do: {:ok, socket |> assign(assigns) |> load()}

  defp load(socket) do
    %{current_user: user, transaction: transaction} = socket.assigns
    assign(socket, :receipts, Receipts.list(user, transaction.id))
  end

  # What is refused before it is sent goes at once, and only what is wrong is said.
  @impl true
  def handle_event("choose", _params, socket) do
    upload = socket.assigns.uploads.receipt

    refused =
      for entry <- upload.entries, error <- upload_errors(upload, entry), do: {entry.ref, error}

    problem =
      case {upload_errors(upload), refused} do
        {[error | _], _} -> error
        {[], [{_, error} | _]} -> error
        {[], []} -> nil
      end

    entries =
      if upload_errors(upload) == [],
        do: Enum.map(refused, &elem(&1, 0)),
        else: Enum.map(upload.entries, & &1.ref)

    socket =
      entries |> Enum.uniq() |> Enum.reduce(socket, &cancel_upload(&2, :receipt, &1))

    {:noreply, assign(socket, :problem, problem)}
  end

  def handle_event("take_away", %{"id" => id}, socket) do
    {:ok, _} = Receipts.remove(socket.assigns.current_user, id)
    {:noreply, socket |> assign(:problem, nil) |> load()}
  end

  defp progress(:receipt, %{done?: true} = entry, socket) do
    %{current_user: user, transaction: transaction} = socket.assigns

    added =
      consume_uploaded_entry(socket, entry, &{:ok, Receipts.add(user, transaction.id, &1.path)})

    case added do
      {:ok, _} -> {:noreply, load(socket)}
      {:error, problem} -> {:noreply, assign(socket, :problem, problem)}
    end
  end

  defp progress(:receipt, _entry, socket), do: {:noreply, socket}

  defp say(problem) when problem in [:type, :not_accepted],
    do: gettext("That isn't a photo or PDF that Spending can keep. Use JPEG, PNG, WebP or PDF.")

  defp say(problem) when problem in [:size, :too_large],
    do:
      gettext("That file is too big. It can be up to %{size}.", size: size(Receipts.max_bytes()))

  defp say(:too_many_files),
    do: gettext("Choose up to %{count} files at a time.", count: @most)

  defp say(_), do: gettext("The file couldn't be kept. Try again.")

  attr :receipt, Receipt, required: true
  attr :user, Spending.User, required: true

  def receipt(assigns) do
    ~H"""
    <a href={~p"/receipts/#{@receipt}"} target="_blank" rel="noopener">
      {if @receipt.type == :pdf, do: gettext("PDF"), else: gettext("Photo")}
      <small>
        {gettext("%{size}, added %{date}",
          size: size(@receipt.size),
          date: @receipt.inserted_at |> Spending.TimeZone.local(@user) |> day()
        )}
      </small>
    </a>
    """
  end

  defp size(bytes) when bytes < 1_000_000,
    do: gettext("%{number} KB", number: max(1, round(bytes / 1000)))

  defp size(bytes),
    do:
      gettext("%{number} MB",
        number:
          bytes
          |> Decimal.div(1_000_000)
          |> Decimal.round(1)
          |> Decimal.normalize()
          |> Decimal.to_string(:normal)
      )

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id} class="receipts">
      <.panel title={gettext("Receipts")} class="form">
        <ul :if={@receipts != []} class="rows">
          <li :for={receipt <- @receipts} :key={receipt.id} id={"receipt-#{receipt.id}"}>
            <.receipt receipt={receipt} user={@current_user} />
            <.button
              phx-click="take_away"
              phx-value-id={receipt.id}
              phx-target={@myself}
              aria-describedby={"receipt-#{receipt.id}"}
            >
              {gettext("Take away")}
            </.button>
          </li>
        </ul>
        <form id="add-receipt" phx-change="choose" phx-submit="choose" phx-target={@myself}>
          <div class="field">
            <label>
              {gettext("Add photos or PDFs, up to %{size} each", size: size(Receipts.max_bytes()))}
              <.live_file_input upload={@uploads.receipt} />
            </label>
            <p :if={@problem} class="error" role="alert">{say(@problem)}</p>
          </div>
        </form>
        <p role="status">
          <span :for={entry <- @uploads.receipt.entries}>
            {gettext("Adding: %{percent}%", percent: entry.progress)}
          </span>
        </p>
      </.panel>
    </div>
    """
  end
end
