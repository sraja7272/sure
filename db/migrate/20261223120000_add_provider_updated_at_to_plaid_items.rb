class AddProviderUpdatedAtToPlaidItems < ActiveRecord::Migration[8.1]
  def change
    add_column :plaid_items, :provider_updated_at, :datetime
  end
end
