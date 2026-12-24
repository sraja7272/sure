# Imports the family's Plaid items that Plaid has updated since our last
# import. Queued by page loads (see AutoSync), so it only makes calls Plaid
# doesn't bill for.
class PlaidUpdatesCheckJob < ApplicationJob
  queue_as :high_priority

  # An import that keeps failing leaves the item looking out of date, so
  # without this every page load would start another.
  FAILED_SYNC_BACKOFF = 1.hour

  def perform(family)
    family.plaid_items.syncable.good.find_each do |plaid_item|
      next if plaid_item.syncing? || recently_failed?(plaid_item)

      plaid_item.sync_later if plaid_item.provider_updates_available?
    rescue => error
      capture_failure(plaid_item, error)
    end
  end

  private
    def recently_failed?(plaid_item)
      last_sync = plaid_item.latest_sync_record
      last_sync.present? && last_sync.failed? && last_sync.created_at > FAILED_SYNC_BACKOFF.ago
    end

    def capture_failure(plaid_item, error)
      DebugLogEntry.capture(
        category: "provider_sync",
        level: "warn",
        message: "Could not check Plaid for updates",
        source: self.class.name,
        provider_key: "plaid",
        family: plaid_item.family,
        metadata: { plaid_item_id: plaid_item.id, error_class: error.class.name }
      )
    end
end
