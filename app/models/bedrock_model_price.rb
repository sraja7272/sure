# What AWS charges for one Amazon Bedrock model, in USD per 1M tokens. Bedrock reports tokens but
# no cost, so LlmUsage prices its calls with these rows. RefreshBedrockPricesJob updates them in
# place every day from AWS's public price list; a call's saved cost never changes afterwards.
class BedrockModelPrice < ApplicationRecord
  # The region whose prices apply. Change it here if the AI endpoint moves to another region.
  REGION = "us-east-1".freeze

  # RefreshBedrockPricesJob's time in config/schedule.yml.
  TIME_ZONE = "America/Chicago".freeze
  PULL_HOUR = 4
  # Leaves room for the job's retries before a pull counts as missed.
  RETRY_WINDOW = 30.minutes

  # Bedrock model IDs are "vendor.model". Claude is left out: AWS doesn't list its prices with
  # the others, and LlmUsage deliberately keeps "anthropic." IDs unpriced.
  MODEL_ID = /\A(?!anthropic\.)[a-z]+\.[a-z]/

  MissingModels = Class.new(StandardError)

  validates :region, :model, presence: true
  validates :prompt_price, :completion_price, numericality: { greater_than: 0 }

  class << self
    # In the shape of an LlmUsage::PRICING row.
    def pricing_for(model)
      price = find_by(region: REGION, model: model)
      { prompt: price.prompt_price.to_f, completion: price.completion_price.to_f } if price
    end

    # Saves today's prices, then prices the calls that were waiting for one. A pull counts as done
    # only when it priced every model in use; otherwise the earlier prices stay.
    def pull!
      rows = PriceList.fetch(REGION)

      transaction do
        upsert_all(rows.map { |row| row.merge(region: REGION) }, unique_by: %i[region model])
        price_waiting_calls
      end

      missing = models_in_use - rows.pluck(:model)
      raise MissingModels, "AWS lists no #{REGION} price for #{missing.to_sentence}" if missing.any?

      Setting.bedrock_prices_pulled_at = Time.current.iso8601
    end

    def pulled_at
      Setting.bedrock_prices_pulled_at.presence&.to_time
    end

    def in_use?
      models_in_use.any?
    end

    # Calls made before a switch to another provider still need their price.
    def needed?
      in_use? || waiting_calls.where("model ~ ?", "^[a-z]+\\.[a-z]").where.not("model LIKE 'anthropic.%'").exists?
    end

    # The Central date of the latest daily pull if it didn't succeed, otherwise nil.
    def missed_pull_on
      return unless in_use?

      now = Time.current.in_time_zone(TIME_ZONE)
      due = now.change(hour: PULL_HOUR)
      due -= 1.day if now < due + RETRY_WINDOW

      due.to_date if pulled_at.nil? || pulled_at < due
    end

    private
      # The configured LLMs' Bedrock IDs. Embedding calls have no usage rows to price.
      def models_in_use
        Ai::Config.current.routes.except(:embed).values.flatten.map { |route| route.model.name }.uniq.grep(MODEL_ID)
      end

      def waiting_calls
        LlmUsage.where(estimated_cost: nil).where("prompt_tokens > 0 OR completion_tokens > 0")
      end

      # The same sum as LlmUsage.calculate_cost.
      def price_waiting_calls
        where(region: REGION).find_each do |price|
          waiting_calls.where(model: price.model).update_all([
            "estimated_cost = ROUND((prompt_tokens * ? + completion_tokens * ?) / 1000000, 6)",
            price.prompt_price, price.completion_price
          ])
        end
      end
  end
end
