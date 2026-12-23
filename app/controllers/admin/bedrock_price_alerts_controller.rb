# frozen_string_literal: true

module Admin
  # The Home page alert about a missed Bedrock price pull.
  class BedrockPriceAlertsController < Admin::BaseController
    def destroy
      Current.user.dismiss_bedrock_price_alert!(Date.iso8601(params[:date].to_s))
      redirect_back_or_to root_path, status: :see_other
    rescue Date::Error
      head :unprocessable_entity
    end
  end
end
