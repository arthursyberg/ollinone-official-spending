defmodule Spending.BrowserTasksTest do
  @moduledoc """
  Main tasks end to end: sign in, connect SimpleFIN, correct a Category in To Review,
  split a purchase, add a receipt, add a Budget, and open a report — with touch alone at
  320px and with the keyboard alone at 1280px (with focus always visible).
  """
  use SpendingWeb.BrowserCase, async: true
  import SpendingWeb.ReceiptCase, only: [png: 0]
  alias PlaywrightEx.Selector

  setup %{conn: conn} do
    app = start_spending(serve: true)
    StandInHub.add_user(app.hub, "ana")
    bank = StandInSimpleFIN.add_bank(app.simplefin, "First Bank")

    account =
      StandInSimpleFIN.add_account(app.simplefin, bank, name: "Checking", balance: "500.00")

    StandInSimpleFIN.add_transaction(app.simplefin, account,
      description: "Mystery Shop",
      amount: "-40.00"
    )

    token = StandInSimpleFIN.setup_token(app.simplefin)

    folder = Path.join(System.tmp_dir!(), "receipts-tasks-#{Ecto.UUID.generate()}")
    File.mkdir_p!(folder)
    on_exit(fn -> File.rm_rf!(folder) end)
    photo = Path.join(folder, "receipt.png")
    File.write!(photo, png())

    %{app: app, conn: conn, token: token, photo: photo}
  end

  @tag :touch
  @tag viewport: %{width: 320, height: 568}
  test "main tasks work with touch alone at 320px", %{
    app: app,
    conn: conn,
    token: token,
    photo: photo
  } do
    page =
      conn
      |> visit(app.url <> "/")
      |> fill_in_role("textbox", "Username", "ana")
      |> tap_role("button", "Sign in")
      |> assert_live()
      |> assert_fits()

    # Connect SimpleFIN
    page =
      page
      |> tap_role("button", "Menu")
      |> tap_role("link", "Settings")
      |> assert_role("heading", "Settings", exact: false)
      |> assert_live()
      |> tap_role("link", "SimpleFIN")
      |> assert_role("heading", "Connect your banks")
      |> assert_live()
      |> assert_fits()
      |> fill_in_role("textbox", "Setup token", token)
      |> tap_role("button", "Connect")
      |> assert_role("link", "See your Accounts")
      |> assert_fits()

    # Correct a Category in To Review
    page =
      page
      |> tap_role("button", "Menu")
      |> tap_role("link", "Transactions")
      |> assert_has("h1", text: "Transactions")
      |> assert_live()
      |> tap_role("link", "To Review")
      |> assert_has("h1", text: "To Review")
      |> assert_live()
      |> assert_fits()
      |> tap_role("checkbox", "Select Mystery Shop")
      |> assert_role("combobox", "Category")
      |> select_role("Category", "Groceries")
      |> tap_role("button", "Change them")
      |> assert_has("[role=status]", text: "1 Transaction changed.")
      |> assert_fits()

    # Split a purchase
    page =
      page
      |> tap_role("link", "All Transactions")
      |> assert_live()
      |> tap_role("link", "Mystery Shop", exact: false)
      |> assert_live()
      |> assert_fits()
      |> tap_role("button", "Split it")
      |> select_role("Category of part 1", "Eating out")
      |> fill_in_role("textbox", "Amount of part 1", "15.00")
      |> tap_role("button", "Save")
      |> assert_live()
      |> assert_fits()

    # Add a receipt
    page =
      page
      |> tap_role("link", "Mystery Shop", exact: false)
      |> assert_live()
      |> upload("Add photos or PDFs", photo, exact: false)
      |> assert_role("link", "Photo", exact: false)
      |> assert_fits()

    # Add a Budget
    page =
      page
      |> tap_role("button", "Menu")
      |> tap_role("link", "Budgets")
      |> assert_live()
      |> tap_role("link", "Add a Budget")
      |> assert_live()
      |> assert_fits()
      |> fill_in_role("textbox", "What to call it", "Monthly")
      |> fill_in_role("textbox", "Groceries", "200.00")
      |> tap_role("button", "Add")
      |> assert_live()
      |> assert_role("heading", "Monthly")
      |> assert_fits()

    # Open a report
    page
    |> tap_role("button", "Menu")
    |> tap_role("link", "Reports")
    |> assert_live()
    |> assert_role("heading", "Money flow")
    |> assert_fits()
  end

  @tag viewport: %{width: 1280, height: 800}
  test "main tasks work with the keyboard alone at 1280px, with focus always visible", %{
    app: app,
    conn: conn,
    token: token,
    photo: photo
  } do
    page =
      conn
      |> visit(app.url <> "/")
      |> tab_to("textbox", "Username")
      |> keyboard_type("ana")
      |> tab_to("button", "Sign in")
      |> keyboard_press("Enter")
      |> assert_live()

    # Connect SimpleFIN
    page =
      page
      |> tab_to("link", "Settings")
      |> keyboard_press("Enter")
      |> assert_role("link", "SimpleFIN")
      |> assert_live()
      |> tab_to("link", "SimpleFIN")
      |> keyboard_press("Enter")
      |> assert_role("heading", "Connect your banks")
      |> assert_live()
      |> tab_to("textbox", "Setup token")
      |> keyboard_type(token)
      |> tab_to("button", "Connect")
      |> keyboard_press("Enter")
      |> assert_role("link", "See your Accounts")

    # Correct a Category in To Review
    page =
      page
      |> tab_to("link", "Transactions")
      |> keyboard_press("Enter")
      |> assert_has("h1", text: "Transactions")
      |> assert_live()
      |> tab_to("link", "To Review")
      |> keyboard_press("Enter")
      |> assert_has("h1", text: "To Review")
      |> assert_live()
      |> tab_to("checkbox", "Select Mystery Shop")
      |> press(":focus", "Space")
      |> assert_role("combobox", "Category")
      |> shift_tab_to("combobox", "Category")
      |> keyboard_type("Groceries")
      |> tab_to("button", "Change them")
      |> keyboard_press("Enter")
      |> assert_has("[role=status]", text: "1 Transaction changed.")

    # Split a purchase
    page =
      page
      |> tab_to("link", "All Transactions")
      |> keyboard_press("Enter")
      |> assert_has("h1", text: "Transactions")
      |> assert_live()
      |> assert_role("link", "Mystery Shop", exact: false)
      |> tab_to("link", "Mystery Shop")
      |> keyboard_press("Enter")
      |> assert_role("button", "Split it")
      |> tab_to("button", "Split it")
      |> keyboard_press("Enter")
      |> assert_role("combobox", "Category of part 1")
      |> tab_to("combobox", "Category of part 1")
      |> keyboard_type("Eating out")
      |> tab_to("textbox", "Amount of part 1")
      |> keyboard_type("15.00")
      |> tab_to("button", "Save")
      |> keyboard_press("Enter")
      |> assert_role("link", "Mystery Shop", exact: false)

    # Add a receipt
    page =
      page
      |> tab_to("link", "Mystery Shop")
      |> keyboard_press("Enter")
      |> assert_role("heading", "Receipts")
      |> assert_live()
      |> tab_to("button", "Add photos or PDFs")
      |> upload("Add photos or PDFs", photo, exact: false)
      |> assert_role("link", "Photo", exact: false)

    # Add a Budget
    page =
      page
      |> tab_to("link", "Budgets")
      |> keyboard_press("Enter")
      |> assert_role("link", "Add a Budget")
      |> assert_live()
      |> tab_to("link", "Add a Budget")
      |> keyboard_press("Enter")
      |> assert_role("textbox", "What to call it")
      |> assert_live()
      |> tab_to("textbox", "What to call it")
      |> keyboard_type("Monthly")
      |> tab_to("textbox", "Groceries")
      |> keyboard_type("200.00")
      |> tab_to("button", "Add")
      |> keyboard_press("Enter")
      |> assert_role("heading", "Monthly")

    # Open a report
    page
    |> tab_to("link", "Reports")
    |> keyboard_press("Enter")
    |> assert_role("heading", "Money flow")
  end

  defp assert_role(page, role, name, opts \\ []) do
    selector = Selector.role(role, name, opts)

    PhoenixTest.Playwright.unwrap(page, fn %{frame_id: frame_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: frame_id,
            method: :waitForSelector,
            params: %{selector: selector, state: :visible, timeout: 10_000}
          },
          10_000
        )

      if response[:error],
        do: raise("assert_role(#{inspect(selector)}) failed: #{inspect(response[:error])}")

      page
    end)
  end

  defp assert_fits(page) do
    evaluate(page, "document.documentElement.scrollWidth <= window.innerWidth", &assert(&1))
  end

  defp tap_role(page, role, name, opts \\ []) do
    selector = Selector.role(role, name, opts)

    PhoenixTest.Playwright.unwrap(page, fn %{frame_id: frame_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: frame_id,
            method: :tap,
            params: %{selector: selector, timeout: 5_000}
          },
          5_000
        )

      if response[:error],
        do: raise("tap(#{inspect(selector)}) failed: #{inspect(response[:error])}")

      page
    end)
  end

  defp select_role(page, name, option_label) do
    selector = Selector.role("combobox", name)

    PhoenixTest.Playwright.unwrap(page, fn %{frame_id: frame_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: frame_id,
            method: :selectOption,
            params: %{selector: selector, options: [%{label: option_label}], timeout: 5_000}
          },
          5_000
        )

      if response[:error],
        do: raise("select_role(#{inspect(selector)}) failed: #{inspect(response[:error])}")

      page
    end)
  end

  defp fill_in_role(page, role, name, text) do
    selector = Selector.role(role, name)

    page
    |> tap_role(role, name)
    |> evaluate_fill(selector, text)
  end

  defp evaluate_fill(page, selector, text) do
    PhoenixTest.Playwright.unwrap(page, fn %{frame_id: frame_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: frame_id,
            method: :fill,
            params: %{selector: selector, value: text, timeout: 5_000}
          },
          5_000
        )

      if response[:error],
        do: raise("fill(#{inspect(selector)}) failed: #{inspect(response[:error])}")

      page
    end)
  end

  defp keyboard_press(page, key) do
    PhoenixTest.Playwright.unwrap(page, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: page_id,
            method: :keyboardPress,
            params: %{key: key}
          },
          5_000
        )

      if response[:error], do: raise("keyboardPress(#{key}) failed: #{inspect(response[:error])}")
      page
    end)
  end

  defp keyboard_type(page, text) do
    PhoenixTest.Playwright.unwrap(page, fn %{page_id: page_id} ->
      response =
        PlaywrightEx.Connection.send(
          PlaywrightEx.Supervisor.Connection,
          %{
            guid: page_id,
            method: :keyboardType,
            params: %{text: text}
          },
          5_000
        )

      if response[:error], do: raise("keyboardType failed: #{inspect(response[:error])}")
      page
    end)
  end

  defp tab_to(page, role, name, max \\ 80) do
    do_tab_to(page, "Tab", role, name, max)
  end

  defp shift_tab_to(page, role, name, max \\ 80) do
    do_tab_to(page, "Shift+Tab", role, name, max)
  end

  defp do_tab_to(_page, _key, role, name, 0) do
    flunk("Could not reach #{role} #{inspect(name)} via Tab")
  end

  defp do_tab_to(page, key, role, name, remaining) do
    page = keyboard_press(page, key)
    info = active_element_info(page)

    if info["focused"] do
      assert info["visible"],
             "Focus not visible on #{inspect(info["tag"])} #{inspect(info["name"])}: #{inspect(info)}"
    end

    if matches_role_name?(info, role, name) do
      page
    else
      do_tab_to(page, key, role, name, remaining - 1)
    end
  end

  defp matches_role_name?(info, role, name) do
    info["role"] == role and String.contains?(info["name"] || "", name)
  end

  defp active_element_info(page) do
    me = self()

    evaluate(
      page,
      """
      (() => {
        const el = document.activeElement
        if (!el || el === document.body || el === document.documentElement) {
          return { focused: false }
        }
        const style = getComputedStyle(el)
        const visibleOutline =
          style.outlineStyle !== "none" && parseFloat(style.outlineWidth) > 0
        const focusVisible = el.matches(":focus-visible")
        const rect = el.getBoundingClientRect()
        const tag = el.tagName.toLowerCase()
        let role = el.getAttribute("role")
        if (!role) {
          if (tag === "a" && el.hasAttribute("href")) role = "link"
          else if (tag === "button" || (tag === "input" && ["submit", "button", "file"].includes(el.type))) role = "button"
          else if (tag === "input" && el.type === "checkbox") role = "checkbox"
          else if (tag === "input" && el.type === "radio") role = "radio"
          else if (tag === "select") role = "combobox"
          else if (tag === "textarea" || (tag === "input" && !["hidden", "file"].includes(el.type))) role = "textbox"
        }
        let name = el.getAttribute("aria-label") || ""
        if (!name && el.id) {
          const lbl = document.querySelector(`label[for="${CSS.escape(el.id)}"]`)
          if (lbl) name = lbl.innerText
        }
        if (!name) {
          const parentLbl = el.closest("label")
          if (parentLbl) name = parentLbl.innerText
        }
        if (!name) name = el.innerText || el.value || ""
        name = name.replace(/\\s+/g, " ").trim()
        return {
          focused: true,
          focusVisible,
          visible: focusVisible && visibleOutline && rect.width > 0 && rect.height > 0,
          tag,
          role,
          name
        }
      })()
      """,
      &send(me, {:active_info, &1})
    )

    assert_receive {:active_info, info}
    info
  end
end
