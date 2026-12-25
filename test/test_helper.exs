{:ok, _} = Spending.TestDatabase.start_link()

# Image tests need a built image, and pictures for the Shop are only taken when asked for:
# see AGENTS.md.
# The time a test may take is for a busy machine: one that waits for something goes on
# as soon as it is there.
ExUnit.start(
  exclude: [:image, :shop],
  capture_log: true,
  max_cases: System.schedulers_online(),
  timeout: 300_000,
  assert_receive_timeout: 10_000
)
