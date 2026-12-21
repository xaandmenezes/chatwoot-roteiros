class AddWhatsappJidIndexToConversations < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  INDEX_NAME = 'index_conversations_on_inbox_id_and_whatsapp_jid'.freeze
  INDEX_EXPRESSION = "inbox_id, (additional_attributes ->> 'whatsapp_jid')".freeze
  INDEX_WHERE = "((additional_attributes ->> 'whatsapp_jid') IS NOT NULL AND (additional_attributes ->> 'whatsapp_jid') <> '')".freeze

  def up
    add_index :conversations,
              INDEX_EXPRESSION,
              name: INDEX_NAME,
              where: INDEX_WHERE,
              algorithm: :concurrently
  end

  def down
    remove_index :conversations, name: INDEX_NAME, algorithm: :concurrently, if_exists: true
  end
end
