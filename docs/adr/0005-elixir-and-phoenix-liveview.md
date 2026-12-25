# Elixir and Phoenix LiveView, not Calendar's stack

Spending is written in Elixir with Phoenix LiveView instead of Calendar's TypeScript, Hono and React. Most of this App is work nobody is watching: many bank connections syncing on their own schedule, one failing without disturbing the rest, all of it carrying on after a restart. The Erlang runtime under Elixir was made for that. LiveView keeps each open page on the server and sends it changes, so live updates need no second mechanism, and there is no JSON API or separate browser app to write and to guard against leaking Hidden purchases.

A throwaway app met the Hub's rules under its sandbox limits (read-only root, no capabilities, non-root user): healthy in about 2 seconds with no database, sign-in with PKCE and rotating refresh tokens against Calendar's stand-in Hub, signed Notices, a scheduled job and a page that updated by itself.

The cost is that Calendar's code can no longer be copied. Its sign-in, session and Notice rules still hold, but are written again, as are its stand-in Hub and test clock. Its seam 2 suite, which is Go, carries over. Interactions that need the server make a trip through the Tunnel, so small things such as tooltips and dragging run in the browser.

It isn't chosen for raw speed. Serving the same 50 Transactions from PostgreSQL, it answered more requests than Hono on two cores (about 4,700 a second against 3,200 to 3,600), but about the same or fewer on one (2,100 to 2,200 against 2,000 to 3,400), and used more memory (about 146 MB against 84 MB). Either is far more than a household needs.

## Considered Options

- **Calendar's stack.** Rejected: it lets the most code be reused and is the one to go back to if this doesn't work out, but it needs a separate job worker, live-update stream, JSON API and browser app.
- **Gleam with Lustre.** Rejected: fully typed and on the same runtime, but its libraries for jobs and Hub sign-in are much younger.
- **Svelte with Hono.** Rejected: a lighter browser app that keeps Calendar's server code, but it leaves the syncing side as it was.
- **Rust with Leptos.** Rejected: the leanest at run time, but Leptos is still before 1.0, and it is slow to build and change.
