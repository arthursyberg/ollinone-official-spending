{:ok, _} = Spending.TestDatabase.start_link()

# Image tests need a built image: see AGENTS.md.
ExUnit.start(exclude: [:image], capture_log: true)
