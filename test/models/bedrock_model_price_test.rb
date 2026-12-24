require "test_helper"

class BedrockModelPriceTest < ActiveSupport::TestCase
  MODEL = "mistral.mistral-large-3-675b-instruct"

  setup do
    @family = families(:dylan_family)
    Setting.bedrock_prices_pulled_at = nil
    Setting.bedrock_unlisted_models = nil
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

  test "a pull counts even when AWS doesn't list the model in use, and the alert names it" do
    use_model "mistral.brand-new"

    assert_difference -> { DebugLogEntry.with_category("bedrock_prices").count }, 1 do
      BedrockModelPrice.pull!
    end

    assert BedrockModelPrice.pulled_at
    assert_equal :unlisted, BedrockModelPrice.alert.kind
    assert_equal [ "mistral.brand-new" ], BedrockModelPrice.alert.models

    use_model MODEL
    assert_nil BedrockModelPrice.alert
  end

  test "a model AWS stops listing keeps its last price and raises the alert" do
    BedrockModelPrice.pull!
    BedrockModelPrice::PriceList.stubs(:fetch).returns([ { model: "xai.grok-4.3", prompt_price: 1, completion_price: 2 } ])
    BedrockModelPrice.pull!

    assert_equal 0.5, BedrockModelPrice.pricing_for(MODEL)[:prompt]
    assert_equal [ MODEL ], BedrockModelPrice.alert.models
  end

  test "is needed for a Bedrock model or calls still waiting for a price" do
    [ MODEL, "ai21.jamba-1-5-large-v1:0" ].each do |model|
      use_model model
      assert BedrockModelPrice.needed?, model
    end

    [ "gpt-4.1", "llama3.1:8b", "hf.co/user/repo", "anthropic.claude-sonnet-4-5-20250929-v1:0",
      "us.anthropic.claude-sonnet-4-5-20250929-v1:0" ].each do |model|
      use_model model
      usage(model: model)
      assert_not BedrockModelPrice.needed?, model
    end

    usage
    assert BedrockModelPrice.needed?
  end

  test "reads the models in use from the AI configuration" do
    Ai::Config.unstub(:current)

    with_env_overrides("OPENAI_ACCESS_TOKEN" => "key", "OPENAI_URI_BASE" => "https://bedrock-runtime.us-east-1.amazonaws.com/openai/v1", "OPENAI_MODEL" => MODEL) do
      assert BedrockModelPrice.in_use?
    end
  end

  test "a pull is overdue before the first one and after a missed one" do
    assert BedrockModelPrice.pull_overdue?

    BedrockModelPrice.pull!
    assert_not BedrockModelPrice.pull_overdue?
    travel(2.days) { assert BedrockModelPrice.pull_overdue? }
  end

  test "a worker that starts right after the scheduled time catches up before the alert is due" do
    Setting.bedrock_prices_pulled_at = Time.utc(2026, 12, 22, 10, 1).iso8601

    travel_to Time.utc(2026, 12, 23, 10, 15) do
      assert BedrockModelPrice.pull_overdue?
      assert_nil BedrockModelPrice.missed_pull_on
    end
  end

  test "no pull is overdue on an install without Bedrock" do
    use_model "gpt-4.1"

    assert_not BedrockModelPrice.pull_overdue?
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
