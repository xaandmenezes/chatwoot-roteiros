class AddUniqueWhatsappJidIndexToConversations < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    add_index :conversations,
              "inbox_id, (additional_attributes ->> 'whatsapp_jid')",
              name: 'index_conversations_on_inbox_id_and_whatsapp_jid',
              unique: true,
              where: "((additional_attributes ->> 'whatsapp_jid') IS NOT NULL AND (additional_attributes ->> 'whatsapp_jid') <> '')",
              algorithm: :concurrently,
              if_not_exists: true
  end
end
