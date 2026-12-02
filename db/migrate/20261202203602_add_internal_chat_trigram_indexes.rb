class AddInternalChatTrigramIndexes < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  def change
    add_index :internal_chat_messages,
              :content,
              using: :gin,
              opclass: :gin_trgm_ops,
              algorithm: :concurrently,
              if_not_exists: true,
              name: 'idx_ic_messages_content_trgm'

    add_index :internal_chat_channels,
              :name,
              using: :gin,
              opclass: :gin_trgm_ops,
              algorithm: :concurrently,
              if_not_exists: true,
              name: 'idx_ic_channels_name_trgm'

    add_index :internal_chat_channels,
              :description,
              using: :gin,
              opclass: :gin_trgm_ops,
              algorithm: :concurrently,
              if_not_exists: true,
              name: 'idx_ic_channels_description_trgm'
  end
end
