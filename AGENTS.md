# Spending (OllinOne App)

An App for OllinOne Hubs that shows each User where their money goes, fed by SimpleFIN. Desktop only. SimpleFIN is the only outside service it contacts. The contract it must keep is OllinOne's `docs/app-package.md`.

Nothing is built yet: the spec is the issue titled "Spec: Spending App". The stack is Elixir with Phoenix LiveView (`docs/adr/0005-elixir-and-phoenix-liveview.md`). Calendar (`arthursyberg/ollinone-official-calendar`) has another stack, so its code can't be copied, but it is the model for how sign-in, sessions, Notices, the test harness and releases behave.

Its look is its own, not Calendar's: `docs/look.md`. Read it before building any screen.

## Agent skills

### Issue tracker

Issues live in GitHub Issues for arthursyberg/ollinone-official-spending, managed with the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default labels: `needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human` and `wontfix`. See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
