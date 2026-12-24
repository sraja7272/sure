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

  # Bedrock model IDs are "vendor.model", read by both Ruby and Postgres. Claude is left out: AWS
  # doesn't list its prices with the others, and LlmUsage keeps "anthropic." IDs unpriced,
  # with or without a "us."-style prefix.
  MODEL_ID = "^(?!([a-z]+\\.)?anthropic\\.)[a-z][a-z0-9]*\\.[a-z][a-z0-9._:-]*$".freeze

  # What super admins are told on Home. `key` identifies what closing the alert hides: one day's
  # missed pull, or the same unlisted models until they change.
  ALERT_KINDS = %w[missed unlisted].freeze
  Alert = Data.define(:kind, :key, :pulled_at, :models)

  validates :region, :model, presence: true
  validates :prompt_price, :completion_price, numericality: { greater_than: 0 }

  class << self
    # In the shape of an LlmUsage::PRICING row.
    def pricing_for(model)
      price = find_by(region: REGION, model: model)
      { prompt: price.prompt_price.to_f, completion: price.completion_price.to_f } if price
    end

    # Saves today's prices, then prices the calls that were waiting for one. A model AWS stops
    # listing keeps its last price.
    def pull!
      rows = PriceList.fetch(REGION)

      transaction do
        upsert_all(rows.map { |row| row.merge(region: REGION) }, unique_by: %i[region model])
        price_waiting_calls
      end

      unlisted = models_in_use - rows.pluck(:model)
      report_unlisted(unlisted) if unlisted.any?
      Setting.bedrock_unlisted_models = unlisted.join(",")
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
      in_use? || waiting_calls.exists?
    end

    # Whether to pull now rather than wait for the schedule: after an upgrade, a switch to Bedrock,
    # or a scheduled time when no worker ran. The retry window doesn't matter here.
    def pull_overdue?
      needed? && pulled_before?(latest_due(Time.current))
    end

    def alert
      if (missed_on = missed_pull_on)
        Alert.new(kind: :missed, key: missed_on.iso8601, pulled_at: pulled_at, models: [])
      elsif (models = Setting.bedrock_unlisted_models.to_s.split(",") & models_in_use).any?
        Alert.new(kind: :unlisted, key: models.sort.join(","), pulled_at: pulled_at, models: models)
      end
    end

    # The Central date of the latest daily pull if it didn't succeed, otherwise nil.
    def missed_pull_on
      return unless in_use?

      due = latest_due(RETRY_WINDOW.ago)
      due.to_date if pulled_before?(due)
    end

    private
      def latest_due(time)
        time = time.in_time_zone(TIME_ZONE)
        due = time.change(hour: PULL_HOUR)
        time < due ? due - 1.day : due
      end

      def pulled_before?(time)
        pulled_at.nil? || pulled_at < time
      end

      # The configured LLMs' Bedrock IDs. Embedding calls have no usage rows to price.
      def models_in_use
        Ai::Config.current.routes.except(:embed).values.flatten.map { |route| route.model.name }.uniq.grep(Regexp.new(MODEL_ID))
      end

      def waiting_calls
        LlmUsage.where(estimated_cost: nil).where("prompt_tokens > 0 OR completion_tokens > 0").where("model ~ ?", MODEL_ID)
      end

      # The same sum as LlmUsage.calculate_cost.
      def price_waiting_calls
        where(region: REGION, model: waiting_calls.distinct.pluck(:model)).find_each do |price|
          waiting_calls.where(model: price.model).update_all([
            "estimated_cost = ROUND((prompt_tokens * ? + completion_tokens * ?) / 1000000, 6)",
            price.prompt_price, price.completion_price
          ])
        end
      end

      def report_unlisted(models)
        DebugLogEntry.capture(
          category: "bedrock_prices",
          level: "warn",
          message: "AWS lists no price for a Bedrock model in use",
          source: name,
          metadata: { region: REGION, models: models }
        )
      end
  end
end
