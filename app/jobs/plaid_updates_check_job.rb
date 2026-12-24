# Imports the family's Plaid items that Plaid has updated since our last
# import. Queued by page loads (see AutoSync), so it only makes calls Plaid
# doesn't bill for.
class PlaidUpdatesCheckJob < ApplicationJob
  queue_as :high_priority

  # How long an item is left alone after an import that did not complete, or a
  # check that failed. Such an import leaves the item looking out of date, and
  # the page reloads itself after a sync, so without this an open page would
  # keep retrying a failure, or restart a sync someone cancelled.
  BACKOFF = 1.hour

  def perform(family)
    family.plaid_items.syncable.good.find_each do |plaid_item|
      next if plaid_item.plaid_provider.nil? || plaid_item.syncing? || backing_off?(plaid_item)

      plaid_item.sync_later if plaid_item.provider_updates_available?
    rescue => error
      capture_failure(plaid_item, error)
      Rails.cache.write(failed_check_key(plaid_item), true, expires_in: BACKOFF)
    end
  end

  private
    def backing_off?(plaid_item)
      last_sync = plaid_item.latest_sync_record
      return true if last_sync && !last_sync.completed? && last_sync.updated_at > BACKOFF.ago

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
