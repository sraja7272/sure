require "test_helper"

class BedrockModelPrice::PriceListTest < ActiveSupport::TestCase
  MODEL = "mistral.mistral-large-3-675b-instruct"
  URL = "https://pricing.us-east-1.amazonaws.com/offers/v1.0/aws/AmazonBedrock/current/us-east-1/index.json"

  setup { @data = JSON.parse(file_fixture("bedrock/price_list.json").read) }

  test "reads the standard input and output price per 1M tokens" do
    row = rows.find { |price| price[:model] == MODEL }

    assert_equal BigDecimal("0.5"), row[:prompt_price]
    assert_equal BigDecimal("1.5"), row[:completion_price]
  end

  test "reads prices quoted per 1M tokens without rescaling them" do
    each_dimension(MODEL) { |dimension| dimension.merge!("unit" => "1M tokens", "pricePerUnit" => { "USD" => "2.25" }) }

    assert_equal BigDecimal("2.25"), rows.find { |price| price[:model] == MODEL }[:prompt_price]
  end

  test "leaves out a model whose price is missing, zero, negative, absurd or in another unit" do
    [ { "pricePerUnit" => {} }, { "pricePerUnit" => { "USD" => "0" } }, { "pricePerUnit" => { "USD" => "-1" } },
      { "pricePerUnit" => { "USD" => "999" } }, { "unit" => "images" } ].each do |bad|
      @data = JSON.parse(file_fixture("bedrock/price_list.json").read)
      each_dimension(MODEL) { |dimension| dimension.merge!(bad) }

      assert_not_includes rows.pluck(:model), MODEL, bad.inspect
    end
  end

  test "keeps a valid price when a second entry for it is unusable" do
    sku, product = @data["products"].find { |_, item| item.dig("attributes", "usagetype").end_with?("#{MODEL}-mantle-input-tokens-standard") }
    @data["products"]["DUPLICATE"] = product.merge("sku" => "DUPLICATE")

    assert_equal BigDecimal("0.5"), rows.find { |price| price[:model] == MODEL }[:prompt_price], sku
  end

  test "fetch reads the region's public file" do
    stub_request(:get, URL).to_return(body: @data.to_json)

    assert_includes BedrockModelPrice::PriceList.fetch("us-east-1").pluck(:model), MODEL
  end

  test "fetch raises one error for a bad status, bad JSON, no prices and no connection" do
    [ { status: 503 }, { body: "<html>" }, { body: "{}" } ].each do |response|
      stub_request(:get, URL).to_return(**response)
      assert_raises(BedrockModelPrice::PriceList::Error) { BedrockModelPrice::PriceList.fetch("us-east-1") }
    end

    stub_request(:get, URL).to_timeout
    assert_raises(BedrockModelPrice::PriceList::Error) { BedrockModelPrice::PriceList.fetch("us-east-1") }
  end

  private
    def rows = BedrockModelPrice::PriceList.new(@data).rows

    def each_dimension(model)
      @data["products"].each do |sku, product|
        next unless product.dig("attributes", "usagetype").include?("#{model}-mantle")

        @data["terms"]["OnDemand"][sku].each_value { |term| term["priceDimensions"].each_value { |dimension| yield dimension } }
      end
    end
end
