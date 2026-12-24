class CreateBedrockModelPrices < ActiveRecord::Migration[8.1]
  def change
    create_table :bedrock_model_prices, id: :uuid do |t|
      t.string :region, null: false
      t.string :model, null: false
      # USD per 1M tokens
      t.decimal :prompt_price, precision: 14, scale: 6, null: false
      t.decimal :completion_price, precision: 14, scale: 6, null: false

      t.timestamps
      t.index [ :region, :model ], unique: true
    end
  end
end
