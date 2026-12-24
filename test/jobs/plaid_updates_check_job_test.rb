require "test_helper"
require "ostruct"

class PlaidUpdatesCheckJobTest < ActiveJob::TestCase
  IMPORTED_AT = Time.utc(2026, 12, 1, 8)

  setup do
    @family = families(:dylan_family)
    @plaid_item = plaid_items(:one)
    @plaid_item.update!(provider_updated_at: IMPORTED_AT)
    @plaid_item.syncs.destroy_all
    @provider = mock("Provider::Plaid")
    Provider::Registry.stubs(:plaid_provider_for_region).returns(@provider)
  end

  test "imports an item Plaid has updated since the last import" do
    plaid_updated(@plaid_item, transactions: IMPORTED_AT + 1.second)

    assert_synced(@plaid_item) { check }
  end

  test "imports when only investments were updated" do
    plaid_updated(@plaid_item, transactions: IMPORTED_AT, investments: IMPORTED_AT + 1.hour)

    assert_synced(@plaid_item) { check }
  end

  test "does not import what was already imported" do
    [ IMPORTED_AT, IMPORTED_AT - 1.hour ].each do |time|
      plaid_updated(@plaid_item, transactions: time)

      assert_not_synced(@plaid_item) { check }
    end
  end

  test "imports an item whose last update was never saved" do
    @plaid_item.update!(provider_updated_at: nil)
    plaid_updated(@plaid_item, transactions: IMPORTED_AT)

    assert_synced(@plaid_item) { check }
  end

  test "does not import when Plaid reports no update" do
    @plaid_item.update!(provider_updated_at: nil)
    @provider.stubs(:get_item).returns(
      OpenStruct.new(status: nil),
      OpenStruct.new(status: OpenStruct.new(transactions: nil, investments: nil))
    )

    assert_no_difference -> { DebugLogEntry.count } do
      2.times { assert_not_synced(@plaid_item) { check } }
    end
  end

  test "skips items that need a new login, are being deleted or are already syncing" do
    @provider.expects(:get_item).never

    @plaid_item.update!(status: :requires_update)
    assert_not_synced(@plaid_item) { check }

    @plaid_item.update!(status: :good, scheduled_for_deletion: true)
    assert_not_synced(@plaid_item) { check }

    @plaid_item.update!(scheduled_for_deletion: false)
    @plaid_item.syncs.create!
    assert_not_synced(@plaid_item) { check }
  end

  test "waits before retrying an item whose last sync failed or was cancelled" do
    plaid_updated(@plaid_item, transactions: IMPORTED_AT + 1.hour)

    [
      { status: "failed" },
      { status: "stale", cancel_requested_at: Time.current },
      { status: "syncing", cancel_requested_at: Time.current }
    ].each do |attributes|
      Sync.where(syncable: @plaid_item).delete_all
      sync = @plaid_item.syncs.create!(created_at: 3.hours.ago, **attributes)
      assert_not_synced(@plaid_item) { check }

      sync.update_columns(updated_at: 2.hours.ago)
      assert_synced(@plaid_item) { check }
    end
  end

  test "waits before repeating a check that failed" do
    Rails.stubs(:cache).returns(ActiveSupport::Cache::MemoryStore.new)
    @provider.stubs(:get_item).raises(Plaid::ApiError.new(code: 500))

    assert_difference -> { DebugLogEntry.count }, 1 do
      2.times { check }
    end

    travel 61.minutes
    plaid_updated(@plaid_item, transactions: IMPORTED_AT + 1.hour)
    assert_synced(@plaid_item) { check }
  end

  test "skips items whose Plaid credentials were removed" do
    Provider::Registry.stubs(:plaid_provider_for_region).returns(nil)

    assert_no_difference -> { DebugLogEntry.count } do
      assert_not_synced(@plaid_item) { check }
    end
  end

  test "imports only the items with newer data, in this family alone" do
    current = create_item(@family, "current")
    other_family = create_item(families(:empty), "other")
    plaid_updated(@plaid_item, transactions: IMPORTED_AT + 1.hour)
    plaid_updated(current, transactions: IMPORTED_AT)
    @provider.expects(:get_item).with(other_family.access_token).never

    assert_difference -> { Sync.where(syncable_type: "PlaidItem").count }, 1 do
      assert_synced(@plaid_item) { check }
    end
  end

  test "records a failed check and still checks the other items" do
    other = create_item(@family, "other")
    @provider.stubs(:get_item).with(@plaid_item.access_token).raises(Plaid::ApiError.new(code: 500))
    plaid_updated(other, transactions: IMPORTED_AT + 1.hour)

    assert_difference -> { DebugLogEntry.count }, 1 do
      assert_synced(other) { check }
    end

    entry = DebugLogEntry.order(:created_at).last
    assert_equal [ "provider_sync", "warn", "PlaidUpdatesCheckJob", "plaid", @family ],
      [ entry.category, entry.level, entry.source, entry.provider_key, entry.family ]
    assert_equal({ "plaid_item_id" => @plaid_item.id, "error_class" => "Plaid::ApiError" }, entry.metadata)
  end

  private
    def check
      PlaidUpdatesCheckJob.perform_now(@family)
    end

    def create_item(family, name)
      family.plaid_items.create!(name: name, plaid_id: "item_#{name}", access_token: "token_#{name}", provider_updated_at: IMPORTED_AT)
    end

    def plaid_updated(item, transactions:, investments: nil)
      status = OpenStruct.new(
        transactions: OpenStruct.new(last_successful_update: transactions),
        investments: OpenStruct.new(last_successful_update: investments)
      )
      @provider.stubs(:get_item).with(item.access_token).returns(OpenStruct.new(status: status))
    end

    def assert_synced(item, &)
      assert_difference(-> { item.syncs.count }, 1, &)
    end

    def assert_not_synced(item, &)
      assert_no_difference(-> { item.syncs.count }, &)
    end
end
