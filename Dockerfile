# Spending's one image ("web" in apps/spending/ollinone.yaml), a Mix release.
# The Hub runs it as this USER with a read-only root, /tmp in memory, every
# capability dropped, and kills it 10 s after SIGTERM.
FROM hexpm/elixir:1.20.5-erlang-29.2.1-alpine-3.24.4 AS build
WORKDIR /app
# The flag lets Erlang run under emulation, when building on an ARM machine.
ENV MIX_ENV=prod ERL_AFLAGS="+JMsingle true"
RUN mix local.hex --force && mix local.rebar --force
COPY mix.exs mix.lock ./
COPY config/config.exs config/prod.exs config/
RUN mix deps.get --only prod --check-locked && mix deps.compile
COPY priv priv
COPY lib lib
COPY assets assets
RUN mix assets.deploy
COPY config/runtime.exs config/
COPY rel rel
RUN mix release

FROM alpine:3.24.4
# What the Erlang runtime needs, and the certificates for SimpleFIN.
RUN apk add --no-cache ca-certificates-bundle libgcc libstdc++ ncurses-libs openssl
WORKDIR /app
# A crash dump would hold people's money data, so none is written.
ENV LANG=C.UTF-8 PORT=8080 RELEASE_TMP=/tmp RELEASE_DISTRIBUTION=none ERL_CRASH_DUMP_SECONDS=0
COPY --from=build /app/_build/prod/rel/spending ./
# The Hub's storage starts as a copy of this folder, owner included.
RUN install -d -o 65534 -g 65534 -m 700 /var/lib/spending/receipts
USER 65534:65534
EXPOSE 8080
CMD ["bin/spending", "start"]
