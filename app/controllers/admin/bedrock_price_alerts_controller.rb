# frozen_string_literal: true

module Admin
  # The Home page alert about Bedrock's prices (BedrockModelPrice.alert).
  class BedrockPriceAlertsController < Admin::BaseController
    def destroy
      kind, key = params.expect(:kind, :key)
      return head :unprocessable_entity unless BedrockModelPrice::ALERT_KINDS.include?(kind)

      Current.user.dismiss_bedrock_price_alert!(kind:, key:)
      redirect_back_or_to root_path, status: :see_other
    end
  end
end
