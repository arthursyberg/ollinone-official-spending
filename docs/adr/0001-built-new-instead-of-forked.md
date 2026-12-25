# Built new instead of forked

OllinOne normally expects existing open source apps to be forked until they comply (OllinOne ADR 0003). We build this App from scratch instead, so that Hub-only sign-in, Core databases, User Deletion and per-Account privacy shape it from the start. The cost is that features which mature money apps already have must be written here.

## Considered Options

- **Fork an existing money app**, such as Actual Budget or Sure. Rejected: it brings features sooner, but its own sign-in, storage and sharing would have to be reworked to meet OllinOne's rules, and kept in step with upstream.
