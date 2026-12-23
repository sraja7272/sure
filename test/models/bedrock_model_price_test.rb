require "test_helper"

class BedrockModelPriceTest < ActiveSupport::TestCase
  MODEL = "mistral.mistral-large-3-675b-instruct"

  setup do
    @family = families(:dylan_family)
    Setting.bedrock_prices_pulled_at = nil
    use_model MODEL
    list_prices
  end

  test "pull! updates each model's one row instead of adding another" do
    BedrockModelPrice.pull!
    list_prices prompt: "0.6"

    assert_no_difference("BedrockModelPrice.count") { BedrockModelPrice.pull! }
    assert_equal BigDecimal("0.6"), BedrockModelPrice.find_by!(region: "us-east-1", model: MODEL).prompt_price
  end

  test "pull! prices only calls with tokens and no cost, the way new calls are priced" do
    waiting = usage(prompt_tokens: 1234, completion_tokens: 567)
    priced = usage(estimated_cost: "9.99")
    failed = usage(prompt_tokens: 0, completion_tokens: 0, metadata: { "error" => "timeout" })
    other = usage(model: "unknown-model")

    BedrockModelPrice.pull!

    assert_equal BigDecimal("0.001468"), waiting.reload.estimated_cost
    assert_equal LlmUsage.calculate_cost(model: MODEL, prompt_tokens: 1234, completion_tokens: 567).to_d, waiting.estimated_cost
    assert_equal BigDecimal("9.99"), priced.reload.estimated_cost
    assert_nil failed.reload.estimated_cost
    assert_nil other.reload.estimated_cost

    list_prices prompt: "5"
    BedrockModelPrice.pull!
    assert_equal BigDecimal("0.001468"), waiting.reload.estimated_cost
  end

  test "a failed pull keeps the last prices and doesn't count as a pull" do
    BedrockModelPrice.pull!
    pulled_at = BedrockModelPrice.pulled_at
    BedrockModelPrice::PriceList.stubs(:fetch).raises(BedrockModelPrice::PriceList::Error)

    travel 1.day do
      assert_raises(BedrockModelPrice::PriceList::Error) { BedrockModelPrice.pull! }
    end

    assert_equal pulled_at, BedrockModelPrice.pulled_at
    assert_equal({ prompt: 0.5, completion: 1.5 }, BedrockModelPrice.pricing_for(MODEL))
  end

  test "a pull without the model in use saves the others but doesn't count" do
    use_model "mistral.brand-new"

    assert_raises(BedrockModelPrice::MissingModels) { BedrockModelPrice.pull! }

    assert_nil BedrockModelPrice.pulled_at
    assert BedrockModelPrice.exists?(model: MODEL)
  end

  test "is needed for a Bedrock model or calls still waiting for a price" do
    assert BedrockModelPrice.needed?

    use_model "gpt-4.1"
    assert_not BedrockModelPrice.needed?

    usage(model: "llama3.1:8b")
    usage(model: "anthropic.claude-sonnet-4-5-20250929-v1:0")
    assert_not BedrockModelPrice.needed?

    usage
    assert BedrockModelPrice.needed?
  end

  test "a pull is missed from 4:30 AM Central, in winter and summer time" do
    { "2026-12-23" => "10:%s", "2026-07-15" => "09:%s" }.each do |date, utc|
      day = Date.iso8601(date)
      Setting.bedrock_prices_pulled_at = Time.utc(*(day - 1).then { [ _1.year, _1.month, _1.day ] }, 10, 1).iso8601

      travel_to(Time.zone.parse("#{date} #{utc % 29} UTC")) { assert_nil BedrockModelPrice.missed_pull_on }
      travel_to(Time.zone.parse("#{date} #{utc % 31} UTC")) do
        assert_equal day, BedrockModelPrice.missed_pull_on
        BedrockModelPrice.pull!
        assert_nil BedrockModelPrice.missed_pull_on
      end
    end
  end

  test "no pull is missed when Bedrock isn't in use" do
    use_model "gpt-4.1"

    assert_nil BedrockModelPrice.missed_pull_on
  end

  private
    def use_model(name)
      route = stub(model: stub(name: name))
      Ai::Config.stubs(:current).returns(stub(routes: { chat: [ route ] }))
    end

    def list_prices(prompt: "0.5")
      BedrockModelPrice::PriceList.stubs(:fetch).with("us-east-1").returns([
        { model: MODEL, prompt_price: BigDecimal(prompt), completion_price: BigDecimal("1.5") }
      ])
    end

    def usage(**attributes)
      @family.llm_usages.create!({ provider: "openai", model: MODEL, operation: "chat", prompt_tokens: 10,
                                   completion_tokens: 5, total_tokens: 15 }.merge(attributes))
    end
end
