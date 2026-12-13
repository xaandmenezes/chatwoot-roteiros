class CreatePsrConversationRecaps < ActiveRecord::Migration[8.1]
  def change
    create_table :psr_conversation_recaps do |t|
      t.bigint :account_id, null: false
      t.bigint :conversation_id, null: false
      t.text :summary_text
      t.bigint :last_message_id
      t.integer :incremental_updates_count, null: false, default: 0
      t.string :status, null: false, default: 'idle'
      t.string :last_error
      t.string :provider_id
      t.string :model
      t.datetime :generated_at
      t.date :daily_updates_date
      t.integer :daily_updates_count, null: false, default: 0
      t.timestamps

      t.index :conversation_id, unique: true, name: 'idx_psr_conversation_recaps_conversation_id'
      t.index [:account_id, :updated_at], name: 'idx_psr_conversation_recaps_account_updated'
    end
  end
end
