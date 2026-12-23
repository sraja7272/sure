# frozen_string_literal: true

module Admin
  # The Home page alert about Bedrock's prices (BedrockModelPrice.alert).
  class BedrockPriceAlertsController < Admin::BaseController
    def destroy
      Current.user.dismiss_bedrock_price_alert!(params.expect(:key))
      redirect_back_or_to root_path, status: :see_other
    end
  end
end
