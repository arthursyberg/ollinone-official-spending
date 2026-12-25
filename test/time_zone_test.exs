defmodule Spending.TimeZoneTest do
  @moduledoc "Each User's time zone, the Admin's default, and the days worked out in them."
  use SpendingWeb.AppCase, async: true

  defp zone(conn) do
    {:ok, view, _} = live(conn, "/settings")

    view
    |> element("#settings_time_zone option[selected]")
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
  end

  test "a new User starts in the Admin's, or in UTC if that is none" do
    for {typed, zone} <- [
          {"America/Chicago", "America/Chicago"},
          {" america/chicago ", "America/Chicago"},
          {"US/Central", "US/Central"},
          {"Mars/Olympus", "UTC"},
          {"", "UTC"}
        ] do
      app = start_spending(config: [default_time_zone: typed])
      assert zone(sign_in(app, "ana")) == zone
    end
  end

  test "a User's own stays when the Admin's changes, and is nobody else's" do
    app = start_spending(config: [default_time_zone: "America/Chicago"])
    conn = sign_in(app, "ana")
    sign_in(app, "ben")
    change_time_zone(conn, "Asia/Tokyo")
    stop_spending(app)
    config = [default_time_zone: "Europe/Prague"]
    app = start_spending(database: app.database, hub: app.hub, config: config)
    assert zone(sign_in(app, "ana")) == "Asia/Tokyo"
    assert zone(sign_in(app, "ben")) == "America/Chicago"
    assert zone(sign_in(app, "cleo")) == "Europe/Prague"
  end

  test "one that isn't there is refused" do
    conn = sign_in(start_spending(), "ana")
    {:ok, view, _} = live(conn, "/settings")

    html =
      render_submit(view, "save", %{
        "settings" => %{"time_zone" => "Mars/Olympus", "month_start" => "1"}
      })

    assert html =~ "Choose one from the list"
    assert zone(conn) == "UTC"
  end

  test "bank Transactions are on the User's day, but a date without a time stays that date" do
    app = start_spending(config: [default_time_zone: "America/Los_Angeles"])
    conn = sign_in(app, "ana")
    bank = StandInSimpleFIN.add_bank(app.simplefin, "Village Bank")
    account = StandInSimpleFIN.add_account(app.simplefin, bank)

    add = fn description, fields ->
      fields =
        for {name, value} <- fields,
            do: {name, if(is_struct(value), do: DateTime.to_unix(value), else: value)}

      StandInSimpleFIN.add_transaction(
        app.simplefin,
        account,
        [description: description] ++ fields
      )
    end

    add.("Evening", posted: ~U[2026-06-13 03:30:00Z])
    add.("Made", transacted_at: ~U[2026-06-10 02:00:00Z], posted: ~U[2026-06-12 00:00:00Z])
    add.("Midnight", posted: ~U[2026-06-08 00:00:00Z])
    add.("Noon", posted: ~U[2026-06-07 12:00:00Z])
    add.("Dateless", pending: true, transacted_at: nil)
    TestClock.set(app.clock, ~U[2026-06-15 03:00:00.000000Z])
    connect_simplefin(conn, StandInSimpleFIN.setup_token(app.simplefin))

    days = fn ->
      {:ok, _, html} = live(conn, "/transactions")

      for row <- html |> LazyHTML.from_document() |> LazyHTML.query("#transactions a"),
          into: %{} do
        [_, day] = Regex.run(~r/Jun (\d+)/, LazyHTML.text(row))
        {row |> LazyHTML.query("b:first-child") |> Enum.at(0) |> LazyHTML.text(), day}
      end
    end

    there = %{
      "Evening" => "12",
      "Made" => "9",
      "Midnight" => "8",
      "Noon" => "7",
      "Dateless" => "14"
    }

    assert days.() == there

    # Moving takes along what is in already.
    change_time_zone(conn, "Pacific/Auckland")
    here = %{there | "Evening" => "13", "Made" => "10", "Dateless" => "15"}
    assert days.() == here
    change_time_zone(conn, "America/Los_Angeles")
    assert days.() == there
  end
end
