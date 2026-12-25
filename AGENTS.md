# Spending (OllinOne App)

An App for OllinOne Hubs that shows each User where their money goes, fed by SimpleFIN. Desktop only. SimpleFIN is the only outside service it contacts. The contract it must keep is OllinOne's `docs/app-package.md`.

The spec is the issue titled "Spec: Spending App". The stack is Elixir with Phoenix LiveView (`docs/adr/0005-elixir-and-phoenix-liveview.md`). Calendar (`arthursyberg/ollinone-official-calendar`) has another stack, so its code can't be copied, but it is the model for how sign-in, sessions, Notices, the test harness and releases behave.

Its look is its own, not Calendar's: `docs/look.md`. Read it before building any screen.

## Commands

Needs Erlang and Elixir as in `.tool-versions`, and Docker running.

| What | Command |
|---|---|
| Everything CI checks except the image and package | `mix check` |
| Seam 1 tests | `mix test`, or `mix test test/notices_test.exs`. `TEST_LOG=info` shows the App's log |
| In two processes at once | `for p in 1 2; do MIX_TEST_PARTITION=$p mix test --partitions 2 & done; wait` (compile first) |
| Image tests | `docker build --platform linux/amd64 -t ollinone-spending:test . && mix test --only image test/image`. `SPENDING_IMAGE` names another tag |
| Package check | `scripts/check-package.sh`, with `-previous DIR` to check it as an update (needs Go) |
| New migration | `MIX_ENV=dev mix ecto.gen.migration NAME` |
| After changing text in `gettext` | `mix gettext.extract` |
| Browser assets for tests that need them | `MIX_ENV=test mix assets.build` |
| Run it | `mix ecto.create && mix phx.server` (http://localhost:8080; PostgreSQL on localhost, or set the `OLLINONE_*` variables in `config/runtime.exs`) |

## Layout

Each module's `@moduledoc` has the detail.

- `config/runtime.exs`: the only place that reads the environment, into `Spending.Config`.
- `lib/spending/instance.ex`: one running Spending (config, clock, database). `Spending.Repo` and `Spending.Clock` find theirs through it, so nothing passes it around.
- `lib/spending/migrator.ex`: migrates in the background at start. `SpendingWeb.Starting` holds pages until it has.
- `lib/spending_web/endpoint.ex`: `/healthz` and `/ollinone/notices` are plugs here (`plugs/`), before sessions and body parsing. Everything else is in `router.ex`.
- `assets/`: plain CSS (no Tailwind) and `app.js`, bundled by esbuild.
- `apps/spending/`: the App Package. `Dockerfile`, `rel/`: the image.
- `test/support/`: the seam 1 harness. `test/image/`: image tests.

## Tests

Test what a browser, the Hub or SimpleFIN can see, never tables or internal modules. Every file starts like this:

```elixir
use SpendingWeb.AppCase, async: true

test "..." do
  app = start_spending()                  # own database, clock and stand-in Hub
  {:ok, view, _html} = live(build_conn(), "/")
  TestClock.advance(app.clock, minute: 15)
  send_notice(app, %{subject: "42"})
end
```

- `start_spending/1` (`test/support/app_case.ex`) lists its options: an empty or unreachable database, a shared Hub, other config. `stop_spending/1` then `start_spending(database: app.database, hub: app.hub)` is a restart. With two running, `use_app/1` picks the one requests go to.
- It costs about 35 ms. Files run at once but tests within a file don't, so split a slow file.
- `StandInHub` does the whole sign-in: Users, Restriction, deletion, failed renewals, and `requests/2` for what reached it. Its `sub`s are unique across tests. Extend it rather than mocking Spending's code.
- For a real browser, `serve/1`.
- What all tests in one VM share: `Spending.PubSub` and the endpoint. Put a `sub` or a UUID in every topic.

## Rules for code

- Read the time with `Spending.Clock.now/0`, never `DateTime.utc_now/0`, and don't let SQL read it (`now()`).
- Start processes under `Spending.Instance` or with `Task`; a bare `spawn` can't find its database in tests. Whatever needs the database waits for `Instance.await_ready/2`.
- Primary keys are UUIDs (`binary_id`).
- Every text a User reads goes through `gettext`.
- `/healthz` never touches the Hub, SimpleFIN or the database.
- Migrations must be safe on data from any earlier version. Raise `dataVersion` in `apps/spending/ollinone.yaml` when one changes the data's shape after a release.
- Commit `mix.lock` with every dependency change.

## Releasing

Publishing a GitHub release `vX.Y.Z` runs `.github/workflows/release.yml`: it pushes the image to `ghcr.io/<owner>/ollinone-spending` and attaches the checked App Package. Set `version` in `apps/spending/ollinone.yaml` first. After the first release, make the `ghcr.io` package public by hand.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for arthursyberg/ollinone-official-spending, managed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human` and `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
