require "test_helper"

class AutoSyncTest < ActionDispatch::IntegrationTest
  setup do
    sign_in @user = users(:family_admin)
    @family = @user.family

    # Start fresh
    Sync.destroy_all
  end

  test "auto-syncs family if hasn't synced" do
    skip "AutoSync functionality temporarily disabled"
    assert_difference "Sync.count", 1 do
      get root_path
    end
  end

  test "auto-syncs family if hasn't synced in last 24 hours" do
    skip "AutoSync functionality temporarily disabled"
    # If request comes in at beginning of day, but last sync was 1 hour ago ("yesterday"), we still sync
    travel_to Time.current.beginning_of_day
    last_sync_datetime = 1.hour.ago

    Sync.create!(syncable: @family, created_at: last_sync_datetime, status: "completed")

    assert_difference "Sync.count", 1 do
      get root_path
    end
  end

  test "does not auto-sync if family has synced today already" do
    travel_to Time.current.end_of_day

    last_created_sync_at = 23.hours.ago

    Sync.create!(syncable: @family, created_at: last_created_sync_at, status: "completed")

    assert_no_difference "Sync.count" do
      get root_path
    end
  end

  test "does not auto-sync if preference is disabled" do
    @family.update!(auto_sync_on_login: false)

    assert_no_difference "Sync.count" do
      get root_path
    end
  end

  test "auto-sync syncs the family once a day" do
    Family.any_instance.expects(:sync_later).once

    get root_path

    assert_response :success
  end

  test "a page load by any member checks Plaid for updates" do
    [ :family_admin, :family_member ].each do |user|
      sign_in users(user)

      assert_enqueued_with(job: PlaidUpdatesCheckJob, args: [ @family ]) { get root_path }
      assert_response :success
    end
  end

  test "page loads by all members share one Plaid check per minute" do
    # The file store, used without Redis, handles expiry differently from the rest.
    Dir.mktmpdir do |dir|
      [ ActiveSupport::Cache::MemoryStore.new, ActiveSupport::Cache::FileStore.new(dir) ].each do |store|
        Rails.stubs(:cache).returns(store)

        sign_in @user
        assert_plaid_checks(1) { get root_path }

        sign_in users(:family_member)
        assert_plaid_checks(0) { get root_path }

        travel 61.seconds
        assert_plaid_checks(1) { get root_path }
      end
    end
  end

  test "only a full page checks Plaid for updates" do
    assert_plaid_checks(0) do
      get root_path, headers: { "X-Sec-Purpose" => "prefetch" }
      get root_path, headers: { "Sec-Purpose" => "prefetch;prerender" }
      get root_path, headers: { "Turbo-Frame" => "modal" }
      get root_path, xhr: true
      get account_path("missing")
      post sync_all_accounts_path
    end
  end

  test "a signed-out visitor does not check Plaid for updates" do
    reset!

    assert_plaid_checks(0) do
      get root_path
      get new_session_path
    end
  end

  test "does not check Plaid for updates if preference is disabled" do
    @family.update!(auto_sync_on_login: false)

    assert_plaid_checks(0) { get root_path }
  end

  test "the page still loads when the Plaid check cannot be queued" do
    PlaidUpdatesCheckJob.stubs(:perform_later).raises(RedisClient::Error, "Redis unavailable")

    get root_path

    assert_response :success
  end

  private
    def assert_plaid_checks(count, &)
      assert_enqueued_jobs(count, only: PlaidUpdatesCheckJob, &)
    end
end
