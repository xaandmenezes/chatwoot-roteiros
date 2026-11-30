class CreateCatalogDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :catalog_deliveries do |t|
      t.references :catalog, null: false, foreign_key: { on_delete: :cascade }
      t.references :conversation, type: :integer, null: false, foreign_key: { on_delete: :cascade }
      t.references :message, type: :integer, null: true, foreign_key: { on_delete: :nullify }
      t.references :user, type: :integer, null: true, foreign_key: { on_delete: :nullify }
      t.string :attempt_key, null: false
      t.string :file_version

      t.timestamps

      t.index [:conversation_id, :attempt_key], unique: true
    end
  end
end
