require "test_helper"

class Admin::BedrockPriceAlertsControllerTest < ActionDispatch::IntegrationTest
  ALERT = "[data-testid='bedrock-price-alert']"

  setup do
    @super_admin = users(:sure_support_staff)
    @missed_on = Date.new(2026, 12, 23)
    BedrockModelPrice.stubs(:missed_pull_on).returns(@missed_on)
  end

  test "a super admin sees the alert on Home and can close it for that day" do
    sign_in @super_admin
    get root_path
    assert_includes css_select(ALERT).text, I18n.t("pages.dashboard.bedrock_price_alert.title")

    delete admin_bedrock_price_alert_path(date: @missed_on.iso8601)
    assert_redirected_to root_path
    get root_path
    assert_select ALERT, count: 0

    BedrockModelPrice.stubs(:missed_pull_on).returns(@missed_on + 1)
    get root_path
    assert_select ALERT, count: 1
  end

  test "there is no alert after a good pull" do
    BedrockModelPrice.stubs(:missed_pull_on).returns(nil)
    sign_in @super_admin
    get root_path

    assert_response :ok
    assert_select ALERT, count: 0
  end

  test "other users never see the alert and can't close it" do
    user = users(:family_admin)
    sign_in user
    get root_path
    assert_select ALERT, count: 0

    delete admin_bedrock_price_alert_path(date: @missed_on.iso8601)
    assert_redirected_to root_path
    assert_nil user.reload.preferences&.dig("dismissed_bedrock_price_alert")
  end

  test "an invalid date is refused" do
    sign_in @super_admin
    delete admin_bedrock_price_alert_path(date: "nope")

    assert_response :unprocessable_entity
  end
end
