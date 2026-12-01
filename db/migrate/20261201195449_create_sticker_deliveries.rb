class CreateStickerDeliveries < ActiveRecord::Migration[8.1]
  def change
    create_table :sticker_deliveries do |t|
      t.references :account, type: :integer, null: false, foreign_key: { on_delete: :cascade }
      t.references :sticker, null: false, foreign_key: { on_delete: :cascade }
      t.references :conversation, type: :integer, null: false, foreign_key: { on_delete: :cascade }
      t.references :message, type: :integer, null: true, foreign_key: { on_delete: :nullify }
      t.references :user, type: :integer, null: true, foreign_key: { on_delete: :nullify }
      t.string :attempt_key, null: false
      t.string :file_version, null: false
      t.integer :in_reply_to_id

      t.timestamps

      t.index [:conversation_id, :attempt_key], unique: true
    end
  end
end
