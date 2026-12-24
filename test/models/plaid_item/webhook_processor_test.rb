require "test_helper"

class PlaidItem::WebhookProcessorTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  DATA_WEBHOOKS = [
    %w[TRANSACTIONS SYNC_UPDATES_AVAILABLE],
    %w[INVESTMENTS_TRANSACTIONS DEFAULT_UPDATE],
    %w[HOLDINGS DEFAULT_UPDATE]
  ].freeze

  setup do
    @plaid_item = plaid_items(:one)
  end

  test "imports when Plaid announces new data" do
    DATA_WEBHOOKS.each do |type, code|
      Sync.destroy_all

      assert_difference -> { @plaid_item.syncs.count }, 1, "#{type}:#{code}" do
        process(type, code)
      end
    end
  end

  test "imports again after a running sync, which may have fetched before the new data" do
    active_sync = @plaid_item.syncs.create!
    active_sync.start!

    DATA_WEBHOOKS.each do |type, code|
      assert_enqueued_with(job: PlaidFollowUpSyncJob, args: [ @plaid_item, { active_sync_id: active_sync.id } ]) do
        process(type, code)
      end
    end
  end

  test "marks the item when a new login is required, without importing" do
    assert_no_difference -> { @plaid_item.syncs.count } do
      process("ITEM", "ERROR", error: { error_code: "ITEM_LOGIN_REQUIRED" })
    end

    assert_predicate @plaid_item.reload, :requires_update?
  end

  test "ignores an unknown webhook or item" do
    assert_no_difference -> { Sync.count } do
      assert_nothing_raised do
        process("TRANSACTIONS", "SOMETHING_NEW")
        process("TRANSACTIONS", "SYNC_UPDATES_AVAILABLE", item_id: "missing")
      end
    end
  end

  private
    def process(type, code, item_id: @plaid_item.plaid_id, error: nil)
      PlaidItem::WebhookProcessor.new({ webhook_type: type, webhook_code: code, item_id: item_id, error: error }.to_json).process
    end
end
