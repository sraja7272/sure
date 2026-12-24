module AutoSync
  extend ActiveSupport::Concern

  included do
    before_action :sync_family, if: :family_needs_auto_sync?
    after_action :check_plaid_for_updates
  end

  private
    def sync_family
      Current.family.sync_later
    end

    def check_plaid_for_updates
      return unless page_view? && Current.family&.auto_sync_on_login

      Current.family.check_plaid_for_updates_later
    rescue StandardError => error
      # The page is already rendered; a queue or cache outage must not fail it.
      Rails.logger.warn("Plaid update check could not be queued: #{error.class}")
    end

    def family_needs_auto_sync?
      return false unless Current.family&.accounts&.active&.any?
      return false if (Current.family.last_sync_created_at&.to_date || 1.day.ago) >= Date.current
      return false unless Current.family.auto_sync_on_login

      Rails.logger.info "Auto-syncing family #{Current.family.id}, last sync was #{Current.family.last_sync_created_at}"

      true
    end
end
