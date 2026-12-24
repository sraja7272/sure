module Family::PlaidConnectable
  extend ActiveSupport::Concern

  # Keeps page loads well inside Plaid's per-item limits on /item/get.
  PLAID_UPDATES_CHECK_INTERVAL = 1.minute

  included do
    has_many :plaid_items, dependent: :destroy
  end

  # Imports whatever Plaid has updated since our last import, at most one check
  # per interval however many members are loading pages.
  def check_plaid_for_updates_later
    # Not `write(unless_exist: true)`: the file store, the default without
    # REDIS_URL, ignores expiry there and would never allow a second check.
    # Two page views racing past this only cost a spare unbilled request.
    cache_key = "family:#{id}:plaid_updates_check"
    return if Rails.cache.exist?(cache_key)

    Rails.cache.write(cache_key, true, expires_in: PLAID_UPDATES_CHECK_INTERVAL)
    PlaidUpdatesCheckJob.perform_later(self)
  end

  def can_connect_plaid_us?
    plaid(:us).present?
  end

  # If Plaid provider is configured and user is in the EU region
  def can_connect_plaid_eu?
    plaid(:eu).present? && self.eu?
  end

  # `institution_id` is optional because it only became available to callers once
  # Link's institution metadata was threaded through. Until then the column was
  # populated during the first sync, by PlaidItem#upsert_plaid_institution_snapshot!.
  # Persisting it here closes the window where a freshly linked item is invisible
  # to the duplicate-connection check in PlaidItemsController -- the item most
  # likely to be re-linked by mistake is the one that was just added.
  def create_plaid_item!(public_token:, item_name:, region:, institution_id: nil)
    public_token_response = plaid(region).exchange_public_token(public_token)

    plaid_item = plaid_items.create!(
      name: item_name,
      plaid_id: public_token_response.item_id,
      access_token: public_token_response.access_token,
      plaid_region: region,
      institution_id: institution_id,
      owner: Current.user
    )

    plaid_item.record_usage
    plaid_item.sync_later

    plaid_item
  end

  def get_link_token(webhooks_url:, redirect_url:, accountable_type: nil, region: :us, access_token: nil, account_selection_enabled: false)
    return nil unless plaid(region)

    plaid(region).get_link_token(
      user_id: self.id,
      webhooks_url: webhooks_url,
      redirect_url: redirect_url,
      accountable_type: accountable_type,
      access_token: access_token,
      account_selection_enabled: account_selection_enabled
    ).link_token
  end

  private
    def plaid(region)
      Provider::Registry.plaid_provider_for_region(region)
    end
end
