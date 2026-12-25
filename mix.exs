defmodule Spending.MixProject do
  use Mix.Project

  def project do
    [
      app: :spending,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      # So that recompiling for gettext.extract raises no warning.
      consolidate_protocols: Mix.env() != :test,
      aliases: aliases(),
      deps: deps(),
      compilers: [:phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      releases: [spending: [include_executables_for: [:unix]]]
    ]
  end

  def application do
    [mod: {Spending.Application, []}, extra_applications: [:logger, :crypto]]
  end

  def cli do
    [preferred_envs: [check: :test, "check.code": :test]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:phoenix, "~> 1.8.19"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, "~> 0.23"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_view, "~> 1.2.0"},
      {:bandit, "~> 1.5"},
      {:jason, "~> 1.2"},
      {:gettext, "~> 1.0"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:lazy_html, ">= 0.1.0", only: :test},
      {:oidcc, "~> 3.9"},
      {:req, "~> 0.7"},
      {:oban, "~> 2.24"},
      {:tz, "~> 0.28.4"},
      {:mudbrick, "~> 0.10.0"},
      {:phoenix_test_playwright, "~> 0.19.0", only: :test, runtime: false}
    ]
  end

  defp aliases do
    [
      "assets.build": ["esbuild.install --if-missing", "compile", "esbuild spending"],
      "assets.deploy": [
        "esbuild.install --if-missing",
        "compile",
        "esbuild spending --minify",
        "phx.digest"
      ],
      # Everything CI checks without Docker images.
      check: [
        "check.code",
        # For the browser tests.
        "assets.build",
        "test --warnings-as-errors"
      ],
      "check.code": [
        "deps.unlock --check-unused",
        "format --check-formatted",
        "compile --warnings-as-errors",
        "gettext.extract --check-up-to-date"
      ]
    ]
  end
end
