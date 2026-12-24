# Imports the family's Plaid items that Plaid has updated since our last
# import. Queued by page loads (see AutoSync), so it only makes calls Plaid
# doesn't bill for.
class PlaidUpdatesCheckJob < ApplicationJob
  queue_as :high_priority

  # How long an item is left alone after its import or its check fails. A
  # failed import leaves the item looking out of date, and the page reloads
  # itself after a sync, so without this an open page would keep retrying.
  FAILURE_BACKOFF = 1.hour

  def perform(family)
    family.plaid_items.syncable.good.find_each do |plaid_item|
      next if plaid_item.plaid_provider.nil? || plaid_item.syncing? || recently_failed?(plaid_item)

      plaid_item.sync_later if plaid_item.provider_updates_available?
    rescue => error
      Rails.cache.write(failed_check_key(plaid_item), true, expires_in: FAILURE_BACKOFF)
      capture_failure(plaid_item, error)
    end
  end

  private
    def recently_failed?(plaid_item)
      last_sync = plaid_item.latest_sync_record
      return true if last_sync&.failed? && (last_sync.failed_at || last_sync.created_at) > FAILURE_BACKOFF.ago

      Rails.cache.exist?(failed_check_key(plaid_item))
    end

    def failed_check_key(plaid_item)
      "plaid_item:#{plaid_item.id}:updates_check_failed"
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
