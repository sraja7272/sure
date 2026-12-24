# Pulls Amazon Bedrock's prices once a day. Does nothing on installs that don't use Bedrock.
class RefreshBedrockPricesJob < ApplicationJob
  queue_as :scheduled

  # Every attempt runs inside BedrockModelPrice::RETRY_WINDOW, after which admins see an alert.
  retry_on BedrockModelPrice::PriceList::Error, wait: 5.minutes, attempts: 4 do |_job, error|
    DebugLogEntry.capture(
      category: "bedrock_prices",
      level: "error",
      message: "Amazon Bedrock prices could not be updated",
      source: name,
      metadata: { exception_class: error.class.name, exception_message: error.message }
    )
  end

  # only_overdue: skip the pull when the latest scheduled one succeeded.
  def perform(only_overdue: false)
    BedrockModelPrice.pull! if only_overdue ? BedrockModelPrice.pull_overdue? : BedrockModelPrice.needed?
  end
end
