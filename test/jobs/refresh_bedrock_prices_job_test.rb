require "test_helper"

class RefreshBedrockPricesJobTest < ActiveJob::TestCase
  test "pulls prices when they are needed" do
    BedrockModelPrice.stubs(:needed?).returns(true)
    BedrockModelPrice.expects(:pull!).once

    RefreshBedrockPricesJob.perform_now
  end

  test "does nothing when Bedrock isn't used" do
    BedrockModelPrice.stubs(:needed?).returns(false)
    BedrockModelPrice.expects(:pull!).never

    RefreshBedrockPricesJob.perform_now
  end

  test "skips a pull that isn't overdue when asked to" do
    BedrockModelPrice.stubs(:needed?).returns(true)
    BedrockModelPrice.stubs(:pull_overdue?).returns(false)
    BedrockModelPrice.expects(:pull!).never

    RefreshBedrockPricesJob.perform_now(only_overdue: true)
  end

  test "retries a failed pull, then records it for admins" do
    BedrockModelPrice.stubs(:needed?).returns(true)
    BedrockModelPrice.expects(:pull!).times(4).raises(BedrockModelPrice::PriceList::Error, "HTTP 503")

    assert_difference -> { DebugLogEntry.with_category("bedrock_prices").count }, 1 do
      perform_enqueued_jobs { RefreshBedrockPricesJob.perform_later }
    end
  end

  test "runs at 4 AM Central every day" do
    schedule = YAML.safe_load_file(Rails.root.join("config/schedule.yml")).fetch("refresh_bedrock_prices")

    assert_equal "0 #{BedrockModelPrice::PULL_HOUR} * * * #{BedrockModelPrice::TIME_ZONE}", schedule["cron"]
    assert Fugit::Cron.parse(schedule["cron"])
  end
end
