# Reads AWS's public Bedrock price list for one region. It needs no AWS account or key.
# https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/using-the-aws-price-list-bulk-api.html
class BedrockModelPrice::PriceList
  Error = Class.new(StandardError)

  URL = "https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonBedrock/current/%{region}/index.json".freeze
  TIMEOUT = 60

  # The standard on-demand price per model ID, e.g.
  # "USE1-mistral.mistral-large-3-675b-instruct-mantle-input-tokens-standard". Batch, flex and
  # priority prices have other endings.
  USAGE_TYPE = /\A[A-Z0-9]+-(?<model>.+)-mantle-(?<side>input|output)-tokens-standard\z/
  UNIT_TOKENS = { "1K tokens" => 1_000, "1M tokens" => 1_000_000 }.freeze
  # Anything above this per 1M tokens is treated as bad source data.
  MAX_PRICE = 10_000

  # @return [Array<Hash>] model, prompt_price and completion_price (USD per 1M tokens)
  def self.fetch(region)
    url = format(URL, region: region)
    response = Ai::Transport::Http.faraday(url, timeout: TIMEOUT).get(url)
    raise Error, "AWS price list request failed: HTTP #{response.status}" unless response.success?

    new(JSON.parse(response.body)).rows.presence || raise(Error, "AWS price list has no usable #{region} prices")
  rescue Faraday::Error, JSON::ParserError => error
    raise Error, "AWS price list could not be read: #{error.class}"
  end

  def initialize(data)
    @products = hash(hash(data)["products"])
    @terms = hash(hash(hash(data)["terms"])["OnDemand"])
  end

  # Only models with one valid input price and one valid output price.
  def rows
    prices = Hash.new { |models, model| models[model] = {} }

    @products.each do |sku, product|
      match = USAGE_TYPE.match(hash(hash(product)["attributes"])["usagetype"].to_s)
      prices[match[:model]][match[:side]] = price(sku) if match
    end

    prices.filter_map do |model, sides|
      next unless sides["input"] && sides["output"]

      { model: model, prompt_price: sides["input"], completion_price: sides["output"] }
    end
  end

  private
    def price(sku)
      dimensions = hash(@terms[sku]).values.flat_map { |term| hash(hash(term)["priceDimensions"]).values }
      return unless dimensions.one?

      tokens = UNIT_TOKENS[dimensions.first["unit"]]
      usd = BigDecimal(hash(dimensions.first["pricePerUnit"])["USD"].to_s, exception: false)
      return unless tokens && usd&.finite?

      per_million = (usd * 1_000_000 / tokens).round(6)
      per_million if per_million.positive? && per_million <= MAX_PRICE
    end

    def hash(value) = value.is_a?(Hash) ? value : {}
end
