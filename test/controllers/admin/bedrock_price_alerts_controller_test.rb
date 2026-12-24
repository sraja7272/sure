require "test_helper"

class Admin::BedrockPriceAlertsControllerTest < ActionDispatch::IntegrationTest
  ALERT = "[data-testid='bedrock-price-alert']"

  setup do
    @super_admin = users(:sure_support_staff)
    show_alert :missed, "2026-12-23"
  end

  test "a super admin sees the alert on Home and can close it for that day" do
    sign_in @super_admin
    get root_path
    assert_includes css_select(ALERT).text, I18n.t("pages.dashboard.bedrock_price_alert.missed_title")

    delete admin_bedrock_price_alert_path(kind: "missed", key: "2026-12-23")
    assert_redirected_to root_path
    get root_path
    assert_select ALERT, count: 0

    show_alert :missed, "2026-12-24"
    get root_path
    assert_select ALERT, count: 1
  end

  test "there is no alert after a good pull" do
    BedrockModelPrice.stubs(:alert).returns(nil)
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

    delete admin_bedrock_price_alert_path(kind: "missed", key: "2026-12-23")
    assert_redirected_to root_path
    assert_nil user.reload.preferences&.dig("dismissed_bedrock_price_alerts")
  end

  test "a model AWS doesn't list is named, and stays closed until the model changes" do
    sign_in @super_admin
    show_alert :unlisted, "mistral.new", models: [ "mistral.new" ]
    get root_path
    assert_includes css_select(ALERT).text, "mistral.new"

    delete admin_bedrock_price_alert_path(kind: "unlisted", key: "mistral.new")
    show_alert :missed, "2026-12-24"
    delete admin_bedrock_price_alert_path(kind: "missed", key: "2026-12-24")

    show_alert :unlisted, "mistral.new", models: [ "mistral.new" ]
    get root_path
    assert_select ALERT, count: 0
  end

  test "an unknown kind of alert is refused" do
    sign_in @super_admin
    delete admin_bedrock_price_alert_path(kind: "other", key: "x")

    assert_response :unprocessable_entity
  end

  private
    def show_alert(kind, key, models: [])
      BedrockModelPrice.stubs(:alert).returns(BedrockModelPrice::Alert.new(kind:, key:, pulled_at: Time.current, models:))
    end
end
