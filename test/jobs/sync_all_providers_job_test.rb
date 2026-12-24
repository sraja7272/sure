require "test_helper"

class SyncAllProvidersJobTest < ActiveJob::TestCase
  test "syncs the family" do
    family = families(:dylan_family)
    Family.stubs(:find_by).with(id: family.id).returns(family)
    family.expects(:sync_later).once

    SyncAllProvidersJob.perform_now(family.id)
  end

  test "ignores a deleted family" do
    Family.any_instance.expects(:sync_later).never

    SyncAllProvidersJob.perform_now("missing")
  end
end
