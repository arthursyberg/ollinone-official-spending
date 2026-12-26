defmodule SpendingWeb.Components do
  @moduledoc """
  The pieces every screen is built from, in the look of `docs/look.md`. Imported
  everywhere. Their styles, and the color names, are in `assets/css/app.css`.
  """
  use Phoenix.Component
  use Gettext, backend: SpendingWeb.Gettext

  use Phoenix.VerifiedRoutes,
    endpoint: SpendingWeb.Endpoint,
    router: SpendingWeb.Router,
    statics: SpendingWeb.static_paths()

  alias Spending.{Account, Category, Locale, Money, Transaction}

  @doc "A flat block with a thick outline and a hard shadow."
  attr :title, :string, required: true
  attr :class, :string, default: nil
  attr :rest, :global
  slot :aside, doc: "at the right of the title, such as a total or a link"
  slot :inner_block, required: true

  def panel(assigns) do
    ~H"""
    <section class={["panel", @class]} {@rest}>
      <header>
        <h2>{@title}</h2>
        {render_slot(@aside)}
      </header>
      {render_slot(@inner_block)}
    </section>
    """
  end

  @doc "A button, or a link that looks like one when it has `href`, `navigate` or `patch`."
  attr :class, :string, default: nil

  attr :rest, :global,
    include: ~w(href navigate patch method download type name value form disabled)

  slot :inner_block, required: true

  def button(%{rest: rest} = assigns)
      when is_map_key(rest, :href) or is_map_key(rest, :navigate) or is_map_key(rest, :patch) do
    ~H"""
    <.link class={["button", @class]} {@rest}>{render_slot(@inner_block)}</.link>
    """
  end

  def button(assigns) do
    assigns = assign(assigns, :rest, Map.put_new(assigns.rest, :type, "button"))

    ~H"""
    <button class={["button", @class]} {@rest}>{render_slot(@inner_block)}</button>
    """
  end

  @doc """
  A labelled field of a form, with what is wrong with it. `type` is that of an
  `<input>`, `"textarea"`, `"select"` or `"radio"`; the last two take `options`,
  as `{text, value}`.
  """
  attr :field, Phoenix.HTML.FormField, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :options, :list, default: []
  attr :rest, :global, include: ~w(autocomplete inputmode list maxlength min max required)

  def input(%{type: "radio"} = assigns) do
    ~H"""
    <fieldset class="field">
      <legend>{@label}</legend>
      <div class="choices">
        <label :for={{text, value} <- @options}>
          <input
            type="radio"
            name={@field.name}
            value={value}
            checked={to_string(@field.value) == value}
          />{text}
        </label>
      </div>
      <.errors field={@field} />
    </fieldset>
    """
  end

  def input(assigns) do
    assigns =
      assign(assigns,
        wrong: assigns.field.errors != [] && "true",
        described: assigns.field.errors != [] && assigns.field.id <> "-errors"
      )

    ~H"""
    <div class="field">
      <label for={@field.id}>{@label}</label>
      <select
        :if={@type == "select"}
        id={@field.id}
        name={@field.name}
        aria-invalid={@wrong}
        aria-describedby={@described}
        {@rest}
      >
        {Phoenix.HTML.Form.options_for_select(@options, @field.value)}
      </select>
      <textarea
        :if={@type == "textarea"}
        id={@field.id}
        name={@field.name}
        aria-invalid={@wrong}
        aria-describedby={@described}
        {@rest}
      >{Phoenix.HTML.Form.normalize_value("textarea", @field.value)}</textarea>
      <input
        :if={@type not in ["select", "textarea"]}
        type={@type}
        id={@field.id}
        name={@field.name}
        value={Phoenix.HTML.Form.normalize_value(@type, @field.value)}
        aria-invalid={@wrong}
        aria-describedby={@described}
        {@rest}
      />
      <.errors field={@field} />
    </div>
    """
  end

  @doc "What is wrong with a field, for one that `input/1` can't draw."
  attr :field, Phoenix.HTML.FormField, required: true

  def errors(assigns) do
    ~H"""
    <p :if={@field.errors != []} id={@field.id <> "-errors"} class="error">
      {Enum.map_join(@field.errors, " ", fn {text, _} -> text end)}
    </p>
    """
  end

  # Before the digits that belong together, but not before the decimals
  @between_digits ~r/(?<=\D)(?=\d{2,3}\D\d|\d{3}$)/u

  @doc "An amount of money, written out in full. `signed` marks a Credit with a plus."
  attr :value, Decimal, required: true
  attr :currency, :string, required: true
  attr :signed, :boolean, default: false
  attr :class, :string, default: nil
  attr :rest, :global

  def amount(assigns) do
    credit = assigns.signed and Decimal.positive?(assigns.value)
    text = Money.format(assigns.value, assigns.currency)
    text = if credit, do: "+" <> text, else: text
    # One too long for its line goes on after a separator, and its sign doesn't stay behind.
    {sign, digits} = if String.length(text) > 14, do: String.split_at(text, 3), else: {"", text}
    digits = if sign == "", do: [digits], else: String.split(digits, @between_digits)
    digits = Enum.intersperse(digits, {:safe, "<wbr>"})
    assigns = assign(assigns, credit: credit, sign: sign, digits: digits)

    ~H"""
    <b class={["amount", @credit && "credit", @class]} {@rest}><span :if={@sign != ""} class="sign">{@sign}</span>{@digits}</b>
    """
  end

  @doc """
  An Account's balance. On a card or a loan it is in words whether it is owed, so
  that no sign needs reading. `class` and other attributes go on the whole.
  """
  attr :account, Account, required: true
  attr :class, :string, default: nil
  attr :rest, :global

  def balance(%{account: account} = assigns) do
    owing = Account.owing?(account) and not Decimal.equal?(account.balance, 0)
    value = if owing, do: Decimal.abs(account.balance), else: account.balance
    assigns = assign(assigns, value: value, owing: owing)

    ~H"""
    <span class={["money", @class]} {@rest}>
      <.amount value={@value} currency={@account.currency} />
      <span :if={@owing}>
        {if Decimal.negative?(@account.balance), do: gettext("owed"), else: gettext("in credit")}
      </span>
    </span>
    """
  end

  @doc "What a kind of Account is called."
  def account_kind(:checking), do: gettext("Checking")
  def account_kind(:savings), do: gettext("Savings")
  def account_kind(:card), do: gettext("Credit card")
  def account_kind(:loan), do: gettext("Loan")
  def account_kind(:investment), do: gettext("Investment")
  def account_kind(:other), do: gettext("Cash or something else")

  @doc "The kinds of Account, as options for `input/1`."
  def account_kinds, do: for(kind <- Account.kinds(), do: {account_kind(kind), kind})

  @doc "The mark on what the App acted on without being sure."
  def to_review(assigns) do
    ~H"""
    <span class="to-review">{gettext("To Review")}</span>
    """
  end

  @doc "The mark on a Transaction that only its User sees."
  def hidden_mark(assigns) do
    ~H"""
    <span class="hidden-mark">{gettext("Hidden")}</span>
    """
  end

  @doc """
  Accounts as cards, one color each, leading to their pages. Grouped, if the User
  has groups, with those that are shared with them last.
  """
  attr :accounts, :list, required: true
  attr :to_review, :boolean, default: false, doc: "only those To Review"
  attr :counted, :boolean, default: false, doc: "only those in the User's own totals"

  def account_cards(assigns) do
    # An Account keeps its color whatever its group, and whichever are shown.
    {grouped, alone} =
      assigns.accounts
      |> Enum.with_index()
      |> Enum.reject(fn {a, _} ->
        (assigns.to_review and Account.to_review(a) == []) or (assigns.counted and not a.counted)
      end)
      |> Enum.split_with(fn {account, _} -> account.group end)

    {shared, alone} = Enum.split_with(alone, fn {account, _} -> account.shared_by end)

    groups = grouped |> Enum.group_by(fn {account, _} -> account.group end) |> Enum.sort()
    rest = if groups == [], do: nil, else: gettext("In no group")
    groups = if alone == [], do: groups, else: groups ++ [{rest, alone}]

    groups =
      if shared == [], do: groups, else: groups ++ [{gettext("Shared with you"), shared}]

    assigns = assign(assigns, :groups, groups)

    ~H"""
    <div id="accounts" class="groups">
      <section :for={{name, accounts} <- @groups}>
        <h3 :if={name}>{name}</h3>
        <ul class="cards">
          <li :for={{account, n} <- accounts} :key={account.id} id={"card-#{account.id}"}>
            <.link navigate={~p"/accounts/#{account}"} style={"background: var(--c#{rem(n, 7) + 1})"}>
              <span class="name">{Account.name(account)} <.icon name={kind_icon(account)} /></span>
              <span :if={account.shared_by} class="owner">
                {if Account.frozen?(account),
                  do: account.shared_by,
                  else: gettext("%{owner}'s", owner: account.shared_by)}
              </span>
              <.balance account={account} />
              <span :if={Account.kind(account) != :other} class="kind">
                {account_kind(Account.kind(account))}
                <.to_review :if={Account.to_review(account) != []} />
              </span>
            </.link>
          </li>
        </ul>
      </section>
    </div>
    """
  end

  defp kind_icon(account) do
    case Account.kind(account) do
      :checking -> "bank"
      :savings -> "coin"
      :card -> "card"
      :loan -> "key"
      :investment -> "chart"
      :other -> "wallet"
    end
  end

  @doc """
  Transactions as rows, each leading to its own page, as
  `Spending.Access.transactions/2` loads them. `more` offers the next ones, with
  the event `"more"`. With the ids that are `selected`, in a form, each of the User's
  own has a checkbox.
  """
  attr :transactions, :list, required: true
  attr :more, :boolean, default: false
  attr :show_account, :boolean, default: true
  attr :selected, MapSet, default: nil
  attr :target, :any, default: nil, doc: "the component that gets the event"

  def transaction_list(assigns) do
    # Those of somebody else have none, but stay in line with the others.
    own = Enum.any?(assigns.transactions, &(&1.account.shared_by == nil))
    assigns = assign(assigns, :boxes, assigns.selected != nil and own)

    ~H"""
    <ul class="rows" id="transactions">
      <li :for={transaction <- @transactions} :key={transaction.id} id={"row-#{transaction.id}"}>
        <label :if={@selected && !transaction.account.shared_by} class="select">
          <input
            type="checkbox"
            id={"select-#{transaction.id}"}
            name="ids[]"
            value={transaction.id}
            checked={transaction.id in @selected}
            aria-label={gettext("Select %{name}", name: Transaction.name(transaction))}
          />
        </label>
        <span :if={@boxes && transaction.account.shared_by} class="no-select"></span>
        <.link navigate={~p"/transactions/#{transaction}"}>
          <span>
            <b>{Transaction.name(transaction)}</b>
            <small>
              {if @show_account,
                do: "#{day(transaction.date)}, #{Account.label(transaction.account)}",
                else: day(transaction.date)}{if transaction.pending, do: ", " <> gettext("Pending")}
            </small>
          </span>
          <.tags tags={Transaction.tags(transaction)} />
          <.to_review :if={Transaction.to_review(transaction) != []} />
          <.hidden_mark :if={Transaction.hidden(transaction)} />
          <span :if={transaction.transfer} class="category moved">
            <.icon name="moved" />{gettext("Moved")}
          </span>
          <.parts
            :if={transaction.transfer == nil or sorted?(transaction)}
            parts={Transaction.parts(transaction)}
            currency={transaction.account.currency}
          />
          <.amount value={transaction.amount} currency={transaction.account.currency} signed />
        </.link>
      </li>
    </ul>
    <.button :if={@more} phx-click="more" phx-target={@target}>{gettext("Show more")}</.button>
    """
  end

  # What a Transfer was guessed to be for says nothing.
  defp sorted?(%{edit: edit} = transaction) do
    (edit != nil and edit.category_id != nil) or transaction.category_by_rule or
      match?([_, _ | _], Transaction.parts(transaction))
  end

  @doc "One Transaction in a line, which leads to its page."
  attr :transaction, Transaction, required: true

  def transaction_line(assigns) do
    ~H"""
    <.link navigate={~p"/transactions/#{@transaction}"}>{Transaction.name(@transaction)}</.link>, {day(
      @transaction.date
    )}, {Account.label(@transaction.account)}
    <.amount value={@transaction.amount} currency={@transaction.account.currency} signed />
    """
  end

  @doc "Tags next to each other, or nothing if there are none."
  attr :tags, :list, required: true

  def tags(assigns) do
    ~H"""
    <span :if={@tags != []} class="tags">
      <span :for={tag <- @tags} class="tag">{tag}</span>
    </span>
    """
  end

  @doc "The Category of a whole Transaction, or each one with its part, from `Transaction.parts/1`."
  attr :parts, :list, required: true
  attr :currency, :string, required: true

  def parts(%{parts: [_, _ | _]} = assigns) do
    ~H"""
    <span class="parts">
      <span :for={part <- @parts} class="part">
        <.category category={part.category} />
        <small>{Money.format(Decimal.abs(part.amount), @currency)}</small>
      </span>
    </span>
    """
  end

  def parts(assigns) do
    ~H"""
    <.category :for={%{category: %Category{} = category} <- @parts} category={category} />
    """
  end

  @doc "A Category's name and icon on its color, which always go together."
  attr :category, Category, required: true

  def category(assigns) do
    ~H"""
    <span class="category" style={"background: var(--c#{@category.color})"}>
      <.icon name={@category.icon} />{Category.name(@category)}
    </span>
    """
  end

  @doc "A date as text."
  def day(date), do: Locale.day(date)

  @doc "A month as text: by its name if it is one of the calendar, or else by its first day."
  def month(%Date.Range{first: first, last: last}) do
    if first.day == 1 and last == Date.end_of_month(first),
      do: Locale.month(first),
      else: day(first)
  end

  @doc "A button that shows only an icon. `label` says what it does."
  attr :icon, :string, required: true
  attr :label, :string, required: true
  attr :rest, :global

  def icon_button(assigns) do
    ~H"""
    <button type="button" class="icon-button" aria-label={@label} title={@label} {@rest}>
      <.icon name={@icon} />
    </button>
    """
  end

  @doc """
  A line icon, hidden from screen readers: words next to it, or a label, say
  what it means. Add one by copying its paths from `docs/look/overview.html`.
  Those of Categories are in `SpendingWeb.CategoryIcons`.
  """
  attr :name, :string, required: true
  attr :size, :integer, default: 18

  def icon(assigns) do
    ~H"""
    <svg class="icon" aria-hidden="true" width={@size} height={@size} viewBox="0 0 24 24">
      <.paths name={@name} />
    </svg>
    """
  end

  @doc "Only what is drawn in it, for a place in another drawing."
  def paths(%{name: "home"} = assigns), do: ~H|<path d="M4 11l8-7 8 7v9H4z" />|

  def paths(%{name: "lines"} = assigns), do: ~H|<path d="M4 6h16M4 12h16M4 18h10" />|

  def paths(%{name: "menu"} = assigns), do: ~H|<path d="M4 6h16M4 12h16M4 18h16" />|

  def paths(%{name: "check"} = assigns), do: ~H|<path d="M4 12l5 6L20 6" />|

  def paths(%{name: "wallet"} = assigns) do
    ~H"""
    <path d="M4 7h14a2 2 0 0 1 2 2v9a2 2 0 0 1-2 2H5a1 1 0 0 1-1-1zM4 7l11-3v3M16 13h.01" />
    """
  end

  def paths(%{name: "card"} = assigns),
    do: ~H|<rect x="3" y="5" width="18" height="14" rx="3" /><path d="M3 10h18" />|

  def paths(%{name: "drag"} = assigns),
    do:
      ~H|<path d="M9 6h.01M15 6h.01M9 12h.01M15 12h.01M9 18h.01M15 18h.01" stroke-width="3.5" />|

  def paths(%{name: "sun"} = assigns) do
    ~H"""
    <circle cx="12" cy="12" r="4" /><path d="M12 2v3M12 19v3M2 12h3M19 12h3M5 5l2 2M17 17l2 2M5 19l2-2M17 7l2-2" />
    """
  end

  def paths(%{name: "sync"} = assigns),
    do: ~H|<path d="M20 11a8 8 0 0 0-14-5L3 9M4 13a8 8 0 0 0 14 5l3-3M3 4v5h5M21 20v-5h-5" />|

  def paths(%{name: "search"} = assigns),
    do: ~H|<circle cx="11" cy="11" r="7" /><path d="M16 16l5 5" />|

  def paths(%{name: "keyboard"} = assigns) do
    ~H"""
    <path d="M2 6h20v12H2zM6 10h.01M10 10h.01M14 10h.01M18 10h.01M7 14h10" />
    """
  end

  def paths(%{name: "gear"} = assigns) do
    ~H"""
    <path d="M4 7h9M19 7h1M4 17h1M11 17h9" /><circle cx="16" cy="7" r="3" /><circle
      cx="8"
      cy="17"
      r="3"
    />
    """
  end

  def paths(%{name: "close"} = assigns), do: ~H|<path d="M5 5l14 14M19 5L5 19" />|

  def paths(%{name: "alert"} = assigns),
    do: ~H|<path d="M12 3l10 18H2z" /><path d="M12 10v5M12 18v.5" />|

  def paths(%{name: "moved"} = assigns), do: ~H|<path d="M4 8h15l-4-4M20 16H5l4 4" />|

  def paths(%{name: "bank"} = assigns),
    do: ~H|<path d="M3 9l9-5 9 5zM5 9v9M12 9v9M19 9v9M3 20h18" />|

  def paths(%{name: "clock"} = assigns),
    do: ~H|<circle cx="12" cy="12" r="9" /><path d="M12 3v9l7 5" />|

  def paths(%{name: "calendar"} = assigns),
    do: ~H|<path d="M4 5h16v15H4zM4 10h16M8 3v4M16 3v4" />|

  def paths(%{name: "bars"} = assigns), do: ~H|<path d="M5 20V10M12 20V4M19 20v-7" />|

  def paths(%{name: "tag"} = assigns), do: ~H|<path d="M4 4h8l8 8-8 8-8-8zM8 8h.01" />|

  def paths(assigns), do: SpendingWeb.CategoryIcons.paths(assigns)

  @doc """
  Readout box for touch and keyboard access on SVG pictures (charts, month circle, bubbles).
  Populated and shown by `assets/js/pictures.js`.
  """
  def picture_tip(assigns) do
    ~H"""
    <div class="picture-tip" aria-live="polite" hidden>
      <span data-tip-text></span>
      <a class="picture-tip-link button" hidden>{gettext("Open")}</a>
    </div>
    """
  end
end
