defmodule Spending.NoticesTest do
  use SpendingWeb.AppCase, async: true

  setup do
    %{app: start_spending(database: :unreachable)}
  end

  test "a signed Notice of an unknown type is confirmed", %{app: app} do
    assert send_notice(app, %{type: "user.renamed"}).status in 200..299
  end

  test "a Notice without a signature is refused", %{app: app} do
    assert send_notice(app, %{type: "user.renamed"}, signature: nil).status == 401
  end

  test "a Notice signed with another key is refused", %{app: app} do
    assert send_notice(app, %{type: "user.renamed"}, key: :another).status == 401
  end

  test "a Notice changed after signing is refused", %{app: app} do
    assert send_notice(app, %{type: "user.renamed"}, tamper: true).status == 401
  end

  test "a garbled signature is refused", %{app: app} do
    assert send_notice(app, %{type: "user.renamed"}, signature: "not base64!").status == 401
  end

  test "a Notice for another App is refused", %{app: app} do
    assert send_notice(app, %{app: "fyi.ollinone.calendar"}).status == 400
  end

  test "a signed body that isn't a Notice is refused", %{app: app} do
    assert send_notice(app, %{}, raw_body: "not json").status == 400
    assert send_notice(app, %{}, raw_body: "[]").status == 400
  end

  test "an oversized Notice is refused", %{app: app} do
    assert send_notice(app, %{}, raw_body: String.duplicate("x", 65 * 1024)).status == 413
  end

  test "every Notice is refused when the Hub's key is unusable" do
    app = start_spending(database: :unreachable, config: [notice_key: "short"])

    assert send_notice(app, %{type: "user.renamed"}).status == 401
  end
end
