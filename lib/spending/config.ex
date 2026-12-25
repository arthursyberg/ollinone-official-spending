defmodule Spending.Config do
  @moduledoc """
  What the Hub tells Spending at start. Read from the environment in
  `config/runtime.exs`; reach it through `Spending.Instance.current().config`.
  """

  @enforce_keys [
    # `https://spending.<domain>`, no trailing slash
    :app_url,
    :database_url,
    # Also the App's id in Notices
    :client_id,
    :client_secret,
    # The public issuer, `https://hub.<domain>/oidc`
    :issuer,
    # Sits at another origin than the issuer
    :discovery_url,
    # Base64 of the Hub's raw 32-byte Ed25519 key
    :notice_key,
    # 64 hexadecimal digits, App Data: derive keys from it, never use it as one
    :secret
  ]
  @derive {Inspect, except: [:database_url, :client_secret, :secret]}
  defstruct @enforce_keys ++
              [
                # The Admin's `DEFAULT_TIMEZONE`, as typed: `Spending.TimeZone.default/0`
                default_time_zone: "UTC",
                # How often to look for SimpleFIN Connections that are due
                sync_check_ms: 30_000,
                # How long a page waits for the migrations before answering 503
                starting_wait_ms: 10_000,
                # How often an open page looks whether its access token has run out
                session_check_ms: 5_000,
                # How long after a change open pages load again, with all that changed meanwhile
                updates_wait_ms: 500,
                # Test images only: when to take an access token to have run out,
                # sooner than the Hub says. nil in every release.
                test_access_token_s: nil,
                # Tests only: where requests for SimpleFIN's hosts really go. nil in every release.
                test_simplefin_url: nil,
                # How long a stop waits for jobs. The Hub kills the container after 10 s.
                jobs_shutdown_ms: 3_000,
                # Where the files of receipts are: the Hub's storage in the image
                receipts_path: "/var/lib/spending/receipts",
                # nil means priv/repo/migrations
                migrations_path: nil
              ]

  @type t :: %__MODULE__{}
end
