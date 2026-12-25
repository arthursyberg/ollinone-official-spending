defmodule Spending.AlertsSyncTest do
  @moduledoc "Broken connections, and what a sync brings."
  use SpendingWeb.PendingCase, async: true
  import SpendingWeb.AlertCase

  test "a broken bank is told on open pages by itself, once, until it works", ctx do
    other = StandInSimpleFIN.add_bank(ctx.simplefin, "City Bank")
    StandInSimpleFIN.add_account(ctx.simplefin, other, name: "Visa")
    connect(ctx)
    overview = open(ctx.conn, "/")
    all = open(ctx.conn, "/alerts")
    assert alerts_of(all) == []

    StandInSimpleFIN.break_bank(ctx.simplefin, ctx.bank, "Sign in again.")
    sync_after(ctx, hour: 6)
    text = "SimpleFIN says about Village Bank: Sign in again."
    until(fn -> has_element?(overview, "#alerts-strip", text) end)
    until(fn -> alerts_of(all) == [{"connection", text}] end)

    sync_after(ctx, hour: 6)
    assert alerts(ctx.conn) == [{"connection", text}]

    StandInSimpleFIN.break_bank(ctx.simplefin, other, "Locked.")
    sync_after(ctx, hour: 6)
    assert length(alerts(ctx.conn)) == 2

    for bank <- [ctx.bank, other], do: StandInSimpleFIN.break_bank(ctx.simplefin, bank, nil)
    sync_after(ctx, hour: 6)
    until(fn -> alerts_of(all) == [] end)
    until(fn -> not has_element?(overview, "#alerts-strip") end)
  end

  test "nobody can turn that off or dismiss it", ctx do
    connect(ctx)
    StandInSimpleFIN.disable_keys(ctx.simplefin)
    sync_after(ctx, hour: 6)
    assert [{"connection", "SimpleFIN no longer accepts" <> _}] = alerts(ctx.conn)

    choose(ctx.conn, on: [""])
    view = open(ctx.conn, "/alerts")
    refute has_element?(view, "#alert-settings input[value=connection]")
    refute has_element?(view, "#alerts button")
    # As a changed page might send them
    render_submit(view, "save", %{"alerts" => %{"off" => ["connection"]}})

    [id] =
      Spending.TestDatabase.query!(ctx.app.database, "SELECT id::text FROM alerts")
      |> List.flatten()

    render_click(view, "dismiss", %{"id" => id})
    assert [{"connection", _}] = alerts(ctx.conn)
  end

  test "a dismissed one stays so when the purchase settles", ctx do
    connect(ctx)
    choose(ctx.conn, on: ["", "large"])
    held = hold(ctx, "Garage", "-800")
    sync_now(ctx)
    assert [{"large", _}] = alerts(ctx.conn)
    dismiss(ctx.conn, "large")

    settle_as(ctx, held)
    sync_now(ctx)
    assert [%{amount: "-$800.00", pending: false}] = rows(ctx.conn)
    assert alerts(ctx.conn) == []
  end

  # Dismisses the one that leads there.
  defp dismiss_about(conn, path) do
    view = once(conn, "/alerts")
    [id] = view |> query("#alerts li:has(a[href='#{path}'])") |> LazyHTML.attribute("id")
    view |> element("##{id} button", "Dismiss") |> render_click()
  end

  test "a dismissed one stays so when its Account turns out to be an earlier one", ctx do
    connect(ctx)
    choose(ctx.conn, on: ["", "low"], amounts: %{low: %{"USD" => "5000"}})
    [earlier] = cards(ctx.conn)
    SpendingWeb.ReconnectCase.disconnect(ctx)
    connect(SpendingWeb.ReconnectCase.renew(ctx))
    [^earlier, new] = cards(ctx.conn)
    assert length(alerts(ctx.conn, "low")) == 2
    dismiss_about(ctx.conn, new)
    assert length(alerts(ctx.conn, "low")) == 1

    ctx.conn |> once(new) |> element("button", "It's the same") |> render_click()
    assert cards(ctx.conn) == [earlier]
    assert alerts(ctx.conn, "low") == []
  end

  defp cards(conn), do: conn |> once("/") |> query("#accounts a") |> LazyHTML.attribute("href")

  test "and when two purchases turn out to be one", ctx do
    held = hold(ctx, "Grand Hotel", "-800")
    connect(ctx)
    choose(ctx.conn, on: ["", "large"], amounts: %{large: %{"USD" => "500"}})
    work_on(ctx, page(ctx.conn, "Grand Hotel"))
    settle_as(ctx, held, amount: "-600")
    unsure(ctx, [1])
    assert length(alerts(ctx.conn, "large")) == 2
    dismiss_about(ctx.conn, page(ctx.conn, "Grand Hotel"))
    say(ctx, :same)
    assert alerts(ctx.conn, "large") == []
  end
end
