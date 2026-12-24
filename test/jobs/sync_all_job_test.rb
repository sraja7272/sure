require "test_helper"

class SyncAllJobTest < ActiveJob::TestCase
  test "syncs every family" do
    family = families(:dylan_family)
    Family.stubs(:find_each).yields(family)
    family.expects(:sync_later).once

    SyncAllJob.perform_now
  end
end
