# Spending (OllinOne App)

An App for OllinOne Hubs that shows each User where their money goes, fed by SimpleFIN. Desktop only. SimpleFIN is the only outside service it contacts. The contract it must keep is OllinOne's `docs/app-package.md`.

The spec is the issue titled "Spec: Spending App". The stack is Elixir with Phoenix LiveView (`docs/adr/0005-elixir-and-phoenix-liveview.md`). Calendar (`arthursyberg/ollinone-official-calendar`) has another stack, so its code can't be copied, but it is the model for how sign-in, sessions, Notices, the test harness and releases behave.

Its look is its own, not Calendar's: `docs/look.md`. Read it before building any screen.

## Commands

Needs Erlang and Elixir as in `.tool-versions`, Docker running, and for browser tests Node with `cd test/browser && npm ci && npx playwright install --only-shell chromium`.

| What | Command |
|---|---|
| Everything CI checks except the image, package and seam 2 | `mix check` |
| Seam 1 tests | `mix test`, or `mix test test/notices_test.exs`. `TEST_LOG=info` shows the App's log |
| In two processes at once | `for p in 1 2; do MIX_TEST_PARTITION=$p mix test --partitions 2 & done; wait` (compile first) |
| Image tests | `docker build --platform linux/amd64 -t ollinone-spending:test . && mix test --only image test/image`. `SPENDING_IMAGE` names another tag |
| Package check | `scripts/check-package.sh`, with `-previous DIR` to check it as an update (needs Go) |
| Seam 2: contract checks on a real Hub | `scripts/seam2.sh`, or `-run TestRestriction` for one (needs Go, Node and Docker Compose; under a minute once the images are built) |
| New migration | `MIX_ENV=dev mix ecto.gen.migration NAME` |
| After changing text in `gettext` | `mix gettext.extract` |
| Browser tests only | `mix test test/browser_test.exs` (builds the assets itself) |
| Pictures of every screen, in `screenshots/` | `SCREENS=1 mix test test/browser_screens_small_test.exs`, or `_empty_` or `_large_` |
| Pictures for the Shop, of an invented household | `mix test --only shop test/browser_shop_pictures_test.exs`, then look at `screenshots/shop-*.png` and copy them to `apps/spending/screenshots/` |
| New locale data (`priv/locales.json`) | `node scripts/locales.mjs` |
| Run it | `mix ecto.create && mix phx.server` (http://localhost:8080; PostgreSQL on localhost, or set the `OLLINONE_*` variables in `config/runtime.exs`). Pages need a Hub to sign in, so to look at a screen take a `screenshot/2` in a browser test |

## Layout

Each module's `@moduledoc` has the detail.

- `config/runtime.exs`: the only place that reads the environment, into `Spending.Config`.
- `lib/spending/instance.ex`: one running Spending (config, clock, database). `Spending.Repo` and `Spending.Clock` find theirs through it, so nothing passes it around.
- `lib/spending/migrator.ex`: migrates in the background at start. `SpendingWeb.Starting` holds pages until it has.
- `lib/spending_web/endpoint.ex`: `/healthz` and `/ollinone/notices` are plugs here (`plugs/`), before sessions and body parsing. Everything else is in `router.ex`.
- `lib/spending/hub.ex`: all talk with the Hub (sign-in, renewal). `sessions.ex`: who a browser belongs to.
- `lib/spending_web/auth.ex`: every page load asks the Hub who is signed in; open pages renew their session. Pages and routes get `@current_user` (`Spending.User`).
- `lib/spending/access.ex`: the only place that decides what a User sees and may change. Start every query from `Access.accounts/2` or `transactions/2`, and fetch with `account!/3`, `transaction!/3`, `transactions!/3` or `category!/3`, saying `:see` or `:change`. What the User can't see raises `NotFound` (404); what they can see but not change, `Forbidden` (403). `seen/1` there is where a Transaction is kept from somebody; totals, refunds, Transfers and Categories follow it.
- `lib/spending/updates.ex`: keeps open pages current. Whatever changes something calls `Updates.changed/1` after the commit (`Categorizing.run/1` does for Transactions), and a page that loads again by itself has a `refresh/1`, which gets the socket and keeps what the User is doing; one that is a form to fill in has none. Another User's pages are told only if `seen/1` there gives something else for them, as an update that comes says that something happened. So something new of an Account or Transaction that others see goes in `seen/1`, only through `Access`, and never what has Hidden or Private things in it, such as a balance.
- `lib/spending/sharing.ex`: sharing an Account with a named User, who can look but not change. For them it has `shared_by`, its owner's name: show `Account.label/1` where Accounts of several Users can be, and offer changes only without `shared_by`. `account.counted` is whether it is in the User's own totals. When somebody can see less than before, `Sharing.tell/1` makes their open pages load again. When two Accounts become one, only the earlier one's sharing stays.
- `lib/spending/user_deletion.ex`: erases a deleted User when the Hub's Notice says so. **Whatever new is stored for a User needs a foreign key that leads to `users` with `on_delete: :delete_all`.** An Account they shared stays without a `user_id`, frozen (`Account.frozen?/1`): what is new on an Account or a Transaction, and not for those it is shared with to see, must be emptied in `freeze/1` there. Tests find what was forgotten; `SpendingWeb.FullLifeCase` says what to do then. Nothing is expected in a frozen Account, so bills and the forecast leave it out.
- `lib/spending/hiding.ex`: Hidden Transactions, marked `hidden` in the `edit`. Others don't see those, nor what would give one away, linked or maybe linked: the view `hidden_transactions` (from the function `find_hidden_transactions()`) has them all, and `Access.seen/1` leaves them out. Whatever new links one Transaction to another needs its place in that function. Show `Transaction.hidden/1`. Wrap a change after which more may be Hidden in `Hiding.telling/3`, so that open pages lose it. Learn and guess nothing from a Hidden one that others could see.
- `lib/spending/accounts.ex`: Accounts with their balances, and their Transactions. `money.ex`: currencies, and reading and writing amounts.
- `lib/spending/locale.ex`: how the User's browser writes amounts, numbers, dates and times. `SpendingWeb.Auth` sets it for the process, so a new process that writes something for a User needs `Locale.put/1`. Files for programs and addresses have `Money.exact/2` instead.
- `lib/spending/account.ex`: what the bank says, what is guessed and what the User chose are separate fields. Show `Account.name/1`, `kind/1` and the `balance` component, never `account.name`. `balance` is below zero when money is owed, whichever sign the bank uses. `account_guess.ex` guesses the kind and that sign during a sync; `Account.to_review/1` says what is unsure.
- `lib/spending/simplefin.ex`: all talk with SimpleFIN, whose texts it cleans. `connections.ex`: a User's SimpleFIN Connections. `sync.ex`: brings in what they hold, and `sync/schedule.ex` starts it when due. An error with `Connection.error_about?/2` means an answer wasn't complete for that Account. `gaps.ex`: when an Account may lack something for good. `encryption.ex`: for access keys.
- `lib/spending/matching.ex`: a pure function that decides what a bank's answer means for what is stored: what settled, is a duplicate or was dropped. `sync.ex` carries out its plan. `duplicates.ex`: what is asked about possible duplicates, on `/review` and a Transaction's page, and making two one. New work of a User on a Transaction needs its place in `add_work/2` and `worked_on/1` there. A dropped Transaction stays stored with `dropped_at`: a query that doesn't start from `Access` must leave those out.
- `lib/spending/same_accounts.ex`: keeps an Account one when it comes under another SimpleFIN id or Connection, by the verdict of the pure `recognizing.ex`, and keeps deleted ones away. When two become one, the new one's row goes: whatever new belongs to an Account must be moved in `become/4` there. Queries that mean "fed by SimpleFIN now" look at `simplefin_connection_id`, as `source_id` stays after disconnecting. One that is `closed` still has it, but nothing is expected of it.
- `lib/spending/time_zone.ex`: each User's time zone, changed on `/settings`, and the days worked out in it.
- `lib/spending/jobs.ex`: runs Oban. Add a job with `Jobs.insert/1`, after what it is about is committed. `every_hour.ex` runs a function each hour.
- `lib/spending/user_lock.ex`: one change to a User's data at a time. Take it before any other lock, or two of them may wait for each other: the User, then Categories, then Transactions.
- `lib/spending/categories.ex`: the household's Categories and what each User hides. Show one with `Category.name/1` (a ready-made one has no `name`) or the `category` component.
- `lib/spending/transaction_edit.ex`: what a User decided about a Transaction, loaded as its `edit`, apart from what the source said. Show its name with `Transaction.name/1`, never `.description`. `merchant.ex`: readable names from banks' texts.
- `lib/spending/edits.ex`: changing one or many Transactions, and undo. Every change a User makes to one goes through `Edits.record/3`; add a new kind of change to its `state/3` and `restore/1`. One deleted by hand is dropped until that can no longer be undone.
- `lib/spending/receipts.ex`: photos and PDFs added to a Transaction (`receipt.ex`), and their files, in `Config.receipts_path`. Its `@moduledoc` says how files and rows are kept together. A receipt's row may be deleted in any way, also by a cascade; `Receipts.clean_up/0` after the commit then deletes the files, and only its `:ok` says that they are gone. `lib/spending_web/receipt_controller.ex` serves them, so that nothing in one can run.
- `lib/spending/transaction_part.ex`: what of a Transaction counts for which Category, always adding up to its amount. Anything by Category adds up `Access.parts/1`, never the view itself, which has a refund's parts twice, joined to `Access.transactions/2`; show `Transaction.parts/1`. `split.ex`: what a User took off for other Categories; what is left has the Transaction's own.
- `lib/spending/refunds.ex`: which purchase a refund pays back, guessed after every `Categorizing.run/1` or said by the User. It goes back to its purchase's Categories unless its User chose one. `refund.ex` is the link that counts.
- `lib/spending/totals.ex`: the only place that adds up money for a period: Net, in and out, each with what was moved, by currency. It takes a selection, whose keys its `@moduledoc` lists, and `Totals.only/3` keeps those Transactions in any query. Without `:accounts`, that is all the User counts as their own; a search has `:seen`, all they can see. With `:categories`, only those parts of a Transaction add up. `by_category/3` gives the totals of each Category, those within others apart. Money that went to a Shared Account is moved only for who counts that one, or selects it. Link every total to `SpendingWeb.Selection.path/1` of its selection, which lists what is behind it.
- `lib/spending_web/selection.ex`: a selection as an address of `/transactions` and as the search form there. A new way to select goes in `Totals.only/3` and here. `saved_filters.ex` keeps such an address, or one of a report, under a name (`saved_filter.ex`), so that its Accounts and Categories follow when one is merged or deleted.
- `lib/spending/report.ex`: a selection by month, Category and merchant (`Totals.by/3`), beside another period. The page, the CSV and the PDF are all drawn from its `list/3`, so a new figure goes there. `lib/spending_web/report_address.ex`: what a report is about as an address, for all three. `export_controller.ex`: the files; what the User can't see, or makes no sense, is a 404. Write CSV only with `SpendingWeb.CSV`, which keeps texts from being formulas, and PDFs only as `report_pdf.ex` does, with fonts from `priv/fonts` (latin letters only: `ReportPDF.boxes?/1` says when a name has others). A test reads a PDF with `Spending.PDFText`.
- `lib/spending/year_in_review.ex`: a calendar year as a report beside the one before, on `/year-in-review`, linked from Reports. A year still running is compared with the same days. `age_of_money.ex`: how long money stays until it is spent, the oldest first, worked out from `Totals.by/3` and today's balances, and stored nowhere. `SpendingWeb.ReportParts` has what both this page and Reports draw.
- `lib/spending/net_worth.ex`: what a User owns minus owes, now and over time. `balance.ex`: what each bank reported and since when, recorded by every sync. Anything over time about a Shared Account must come from what its viewer sees, as `NetWorth` does, never from `Balance`. `possessions.ex`: homes, cars and the like, with typed values. `holding.ex`: what an investment Account holds. `loan.ex`: when a loan is paid off. Only its owner sees either.
- `lib/spending/budgets.ex`: a User's Budgets, their limits by Category (each amount with the day `since` which it holds, for what rolls over) and whom they are shared with. `list/1` gives a `BudgetPlan` for each, worked out by the pure `budget_plan.ex`: `lines` with `limit`, `spent` and `left`, and `to_assign`. Draw one with `SpendingWeb.Budget.limits`. Whoever it is shared with gets only its lines, without what is Hidden from anyone: what a User's money comes to for somebody else is always from `Totals.by_category/3` with `shown_to`, and links between Transactions count there as `Access.transfers/2` and `parts/2` say.
- `lib/spending/goals.ex`: what a User saves for, in their order, from their own Accounts only. `Goals.plan/1` loads what the pure `goal_plan.ex` needs, which shares out the money so that none counts twice, and gives `this_month`: by currency, what is `planned` to be set aside and what is `still` to be.
- `lib/spending/forecast.ex`: what each Account may come to on each of the next 12 months' days, stored nowhere. The pure `forecast_plan.ex` works it out from the balance, the Recurring Transactions and what else is `typical`: the median of three times 30 days (`Totals.by/3`). It has `days`, `lowest` and `below`. `one_off.ex` is what a User tries, which has no table.
- `lib/spending/recurring.ex`: Recurring Transactions (bills, subscriptions, paychecks), found again at every load from what the User sees, and stored nowhere. `list/1` gives a `RecurringPlan` for each: `amount` (below zero for a bill), `yearly`, `next`, `missed`, `rise`, `new`, and `rows`, the Transactions it is from, which are its only identity. `still_expected/2` is what this month still brings, by currency; `RecurringPlan.days/3` the days one is expected on in any period. The pure `recurring_finder.ex` decides what repeats, `recurring_plan.ex` the rest, `cadence.ex` how often. `recurring_choice.ex` is what an Account's User said about one, known again by its Transactions. Draw them with `SpendingWeb.Recurring` (`coming_up`, `calendar`, `rows`).
- `lib/spending/left_to_spend.ex`: Left to Spend of a month, by currency. It loads what the pure `left_to_spend_plan.ex` needs, which has each part of the sum, `everyday` spending by day (without what repeats: the `:everyday` selection) and `daily`. Goals count with what is `planned`, so setting it aside changes nothing.
- `lib/spending/overview.ex`: which sections the Overview (`overview_live.ex`) shows a User, and in what order. A new section goes in the list there and in `part/1` of the page. Its pictures are `SpendingWeb.MonthCircle` and `SpendingWeb.Bubbles`.
- `lib/spending/alerts.ex`: what a User is told (`alert.ex`). `check/1` finds every problem again from what the User can see, and stores only which ones they were told of and dismissed, so one problem is one Alert until it is gone. Pages call it, and `alerts/check.ex` does by itself, after a sync and every hour. A new kind goes in the list in `alert.ex`, in a `find/3` there, and in words in `SpendingWeb.Alerts`; `alert_settings.ex` has which ones a User wants and their limits.
- `lib/spending/transfers.ex`: which Debit became which Credit in another of the User's Accounts, guessed after the refunds or said by the User. `transfer.ex` is the link that counts; start from `Access.transfers/1`, as it holds everyone's. `transaction.transfer` is nil if the User can't see the other side.
- `lib/spending/month.ex`: the User's month, which starts on the day they chose. `lib/spending_web/components/net.ex`: the Net panel of a month, for any page with `handle_params`. `find.ex`: finding a Transaction to link to another, and `merchant/1`, the one way to tell that two are from the same shop. `guessed_links.ex`: replaces guessed refunds and Transfers without touching what is the same.
- `lib/spending_web/components/chart.ex`: charts, drawn as SVG on the server with a table as their text form: `<Chart.line id title points currency path />`, with `estimate` for what is none yet and `compared` for a second line, and of a report `Chart.months`, `Chart.flow` and `Chart.bars`.
- `lib/spending_web/components/sync_status.ex`: how current a SimpleFIN Account is and what is wrong. Also `moment/2`, a time on the User's clock.
- `lib/spending/categorizing.ex`: gives each Transaction a Category by itself, from the User's Rules, what was learned and then `merchant_list.ex`; a new source goes in its `guess/3`. Call `Categorizing.run/1` after committing anything that adds or renames Transactions, and never inside a transaction. `corrected/2` lets older ones that weren't sure follow what a User chose. Show `Transaction.category/1`; `Transaction.to_review/1` says what is unsure, and `/review` lists it.
- `lib/spending/rules.ex`: a User's Rules (`rule.ex`), their order, their preview (done for real, then rolled back) and what they give. That is stored in the `*_by_rule` fields and `splits_by_rule`, and counts only where the `edit` decided nothing: show `Transaction.tags/1`, `name/1` and `parts/1`. `edit.splits` count only with `splits_chosen`.
- `lib/spending_web/router.ex`: new pages go in the `live_session`, new plain routes through `[:browser, :session]`. `test/access_test.exs` fails for one without a session.
- `lib/spending_web/components.ex`, `components/layouts.ex`: the shared look, below.
- `assets/`: plain CSS (no Tailwind) and `app.js`, bundled by esbuild. When a page updates, what has an `id` stays where it is on the screen (`place.js`), so rows of a list with something to click need one, and the same as `:key`. A `<details>` keeps open only with `JS.ignore_attributes("open")`. A form that isn't sent as it is typed (`phx-change`) loses what is typed if the server draws that field differently.
- `apps/spending/`: the App Package. `Dockerfile`, `rel/`: the image.
- `test/support/`: the seam 1 harness. Every open page loads again after each change, so a test that leaves many open gets slower with all it does, and with over 15 it fails: open a page for one look or one thing to do there with `once/2` or `read_page/2`, and with `live/2` only what must stay open. `mix test --slowest` runs one test at a time, so use it only to look for slow ones. `test/image/`: image tests. `test/seam2/`: the App Package on a real Hub, in Go with OllinOne's harness. It drives pages over HTTP as the browser does (`page_test.go`) and sets `SPENDING_TEST_ACCESS_TOKEN_SECONDS`, which no release may. The OllinOne commit is pinned in `scripts/seam2.sh`, `scripts/check-package.sh` and `test/seam2/go.mod`: raise them together.

## Screens

Read `docs/look.md` first. A page is:

```heex
<Layouts.app page={:budgets} title={gettext("Budgets")}>
  <.panel title={gettext("This month")}>
    <:aside><.link navigate={~p"/budgets"}>...</.link></:aside>
    <.button phx-click="add">{gettext("Add")}</.button>
  </.panel>
</Layouts.app>
```

- `Layouts.app` draws the top bar, the links within a part such as Settings, and the page's `h1` (for screen readers only). Add the page to `pages/0` there; one that isn't in it takes the `page` of the one it belongs to.
- A key does what has it in `data-shortcut` (`assets/js/shortcuts.js`), such as `a` for the page's button that adds something. Say so in `shortcuts/1` in `layouts.ex`. The sync button of the top bar is `SpendingWeb.SyncNow`.
- Something that asks for much at once, as the Overview does, uses `Repo.together/1`.
- `Layouts.message` is for dead ends and errors.
- `SpendingWeb.Components` (imported everywhere): `panel`, `button` (a link when it has `href`, `navigate` or `patch`), `icon_button`, `icon`, `input` (a form field with its errors), `amount`, `balance` (an Account's, with "owed" in words), `to_review`, `category`, `account_cards`, `transaction_list`, `transaction_line`, `parts`, `tags`. For a Transaction that is only looked at, `SpendingWeb.SharedTransaction`; for possible duplicates, `SpendingWeb.DuplicatesComponent`; for refunds, `SpendingWeb.RefundComponent`; for Transfers, `SpendingWeb.TransferComponent`. For a list to select from, with changing many and undo, use `SpendingWeb.TransactionsComponent`. Icons are added one at a time from `docs/look/overview.html`; those of Categories are in `category_icons.ex`.
- Colors are CSS variables with the names in `docs/look.md` (`var(--c1)`), already right for both modes. Write no color elsewhere. A page can load nothing from another host, nor run an inline script (Content-Security-Policy in `router.ex`).

## Tests

Test what a browser, the Hub or SimpleFIN can see, never tables or internal modules (only the tests of User Deletion look there). Every file starts like this:

```elixir
use SpendingWeb.AppCase, async: true

test "..." do
  app = start_spending()                  # own database, clock, stand-in Hub and SimpleFIN
  conn = sign_in(app, "ana")              # adds the User to the Hub if needed
  {:ok, view, _html} = live(conn, "/")    # always from this same conn
  TestClock.advance(app.clock, minute: 15)
  send_notice(app, %{subject: StandInHub.sub(app.hub, "ana")})
end
```

- `start_spending/1` (`test/support/app_case.ex`) lists its options: an empty or unreachable database, a shared Hub, other config. `stop_spending/1` then `start_spending(database: app.database, hub: app.hub)` is a restart. With two running, `use_app/1` picks the one requests go to.
- It costs about 35 ms. Files run at once but tests within a file don't, so split a slow file.
- `StandInHub` does the whole sign-in: Users, Restriction, deletion, failed renewals, and `requests/2` for what reached it. Its `sub`s are unique across tests. Extend it rather than mocking Spending's code.
- `StandInSimpleFIN` is what banks hold, and enforces SimpleFIN's limits: script it with `add_bank`, `add_account`, `add_transaction`, `change_transaction`, `settle_transaction`, `update_account`, `renew_ids`, `break_bank`, `answer_next` (its `@moduledoc` has an example), then `connect_simplefin(conn, StandInSimpleFIN.setup_token(app.simplefin))`. End with `misuse/1 == []`. For later syncs, `use SpendingWeb.SyncCase` (`buy`, `sync_after`, `sync_now`, `restart`): advancing the clock six hours always makes one due. `SpendingWeb.PendingCase` adds helpers for Pending purchases and duplicates, `SpendingWeb.ReconnectCase` for disconnecting and Accounts that come back.
- `use SpendingWeb.ReportsCase` has two months of money and reads `/reports`. `use SpendingWeb.SpeedCase` has ten years of it, and `quick?/3`.
- `use SpendingWeb.FullLifeCase`: a User who has something in every table (`live_fully/1`). A new table fails its tests until she has something there too.
- `import SpendingWeb.ReceiptCase`: `attach/4` adds a receipt, `contents/2` opens all of a Transaction, and `files/1` is what the App's storage holds (`app.receipts`, the same after a restart).
- `use SpendingWeb.RecurringCase`: `repeat/5` adds what repeats, and `bill/2`, `coming_up/1` and others read `/bills`.
- `use SpendingWeb.BudgetCase`, or import it: `add_budget/4`, `share_budget/3` and `limits/2`, which reads `/budgets`.
- `use SpendingWeb.OverviewCase`: `middle/1` and `sum/1` read Left to Spend, `bubbles/1`, `day/2` and `sections/1` the rest of `/`.
- `use SpendingWeb.ForecastCase`: `quiet/3` and `household/1` make an Account, and `points/1` reads the chart on `/forecast`.
- `import SpendingWeb.AlertCase`: `alerts/1` reads `/alerts`, with `dismiss/2` and `choose/2`.
- `add_account/2`, `add_transaction/3` and `add_category/2` add them as a User does, and return their page's path. `share/3` and `stop_sharing/2` share an Account. `change_time_zone/2` moves a User.
- **Every new page, file, search, live update or thing made from Transactions must be checked for traces of a Hidden one**: `SpendingWeb.Traces` (`test/support/traces.ex`) looks at everything a viewer can reach, and its `@moduledoc` says what to add for what. `use SpendingWeb.HiddenCase` has an Account shared with Ben and `hide/3`; then `everything/2` before and after with `assert_same/2`, `assert_no_trace/3`, and `watch/1` for open pages. Never exempt a route there to make a test pass.
- `sign_in/2` once per User gives several Users at once. `TestBrowser` is one browser over time, following redirects to the Hub and back.
- For what needs a real browser, `use SpendingWeb.BrowserCase, async: true` (example: `test/browser_test.exs`). `assert_accessible/1`, `assert_translated/2` and `screenshot/2` look at what a page is after something was done.
- `SpendingWeb.Screens` (`test/support/screens.ex`) finds every page from the router, for a User with nothing, some of everything, or very much. `test/browser_screens_*` walk them all, with whatever opens on them, for accessibility and layout in both modes; `test/polish_*` find texts that skip `gettext` and dates and amounts that skip `Locale`, in the made-up locale `en-XA`, which marks both. So a new page needs nothing but to be reachable by a link in `fill/2` there. Look at its pictures, and compare them with `docs/look/`.
- A page makes several queries, and what it reads may come or go between two of them. `use SpendingWeb.MeanwhileCase` has `assert_holds_up/4`, which tries every such moment.
- Waits are long, so that a busy machine fails nothing, and return as soon as they can: use `until/1`, never a short deadline. The clock stands still, so Transactions of one day come in no set order: give them different days where order matters.
- `cut_off/2` cuts a browser's connection to an app started with `serve: true` while something happens.
- `until/1` waits for what Spending does by itself. Advancing the clock 15 minutes makes open pages renew their session.
- What all tests in one VM share: `Spending.PubSub` and the endpoint. Put a `sub` or a UUID in every topic.

## Rules for code

- Read the time with `Spending.Clock.now/0`, never `DateTime.utc_now/0`, and don't let SQL read it (`now()`).
- Start processes under `Spending.Instance` or with `Task`; a bare `spawn` can't find its database in tests. Whatever needs the database waits for `Instance.await_ready/2`.
- Setup tokens and access keys never reach a log, a page or a job's arguments. `test/simplefin_secrets_test.exs` checks.
- Money is `Decimal` in Elixir and `numeric` in PostgreSQL, never a float. Add up in SQL, by currency. A Debit is negative.
- "Today" for a User is `Spending.TimeZone.today/1` (`SpendingWeb.Today.date/1` in a page). Show a time only through `TimeZone.local/2`.
- Primary keys are UUIDs (`binary_id`).
- Every text a User reads goes through `gettext`, which writes a number in it as the User does. A year goes in as text, or it gets a thousands separator.
- `/healthz` never touches the Hub, SimpleFIN or the database.
- Migrations must be safe on data from any earlier version. Raise `dataVersion` in `apps/spending/ollinone.yaml` when one changes the data's shape after a release.
- Commit `mix.lock` with every dependency change.

## Releasing

1. In `apps/spending/ollinone.yaml`, raise `version`, say what is new in `changes` (from the second release on), and raise `dataVersion` if the data's shape changed. If a screen in the Shop's pictures changed, take them again.
2. Publish a GitHub release `vX.Y.Z` from `main`, once CI passed there. That runs `.github/workflows/release.yml`, which pushes the image to `ghcr.io/<owner>/ollinone-spending` and attaches the checked App Package, `ollinone-package.tar.gz`.
3. After the first release only, the repo owner makes the `ghcr.io` package public by hand (Package settings, Change visibility), or no Hub can download it.
4. Propose the attached package to `arthursyberg/ollinone-community-source` as `apps/spending/`, in a pull request for the repo owner to merge.

`{{IMAGE}}` may be in the manifest only once, at `image:`, or the release stops after it has pushed the image.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for arthursyberg/ollinone-official-spending, managed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human` and `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
