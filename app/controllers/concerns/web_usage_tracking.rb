module WebUsageTracking
  extend ActiveSupport::Concern

  included do
    after_action :capture_daily_web_usage
  end

  private
    def capture_daily_web_usage
      return unless page_view?
      return unless Usage.enabled?("web_ui_served_daily")

      Usage.capture(
        "web_ui_served_daily",
        user: Current.user,
        date: Time.current.in_time_zone(resolved_timezone).to_date,
        ip: request.remote_ip
      )
    rescue StandardError => error
      # Resolving request context for analytics must not fail the UI.
      Rails.logger.debug("Daily web usage capture skipped: #{error.class}")
    end

    # A signed-in user was shown a full page, as opposed to part of one, a
    # link the browser fetched ahead of a click, or a failed request.
    def page_view?
      return false unless Current.user && request.get? && response.status == 200 && response.media_type == "text/html"
      return false if controller_path.start_with?("api/")
      return false if request.xhr? || turbo_frame_request?

      %w[Purpose Sec-Purpose X-Sec-Purpose].none? { |header| request.headers[header].to_s.match?(/prefetch|prerender/i) }
    end
end
