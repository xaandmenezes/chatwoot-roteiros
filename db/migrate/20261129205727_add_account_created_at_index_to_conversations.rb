class AddAccountCreatedAtIndexToConversations < ActiveRecord::Migration[7.1]
  disable_ddl_transaction!

  def change
    add_index :conversations, [:account_id, :created_at],
              name: 'index_conversations_on_account_id_and_created_at',
              algorithm: :concurrently,
              if_not_exists: true
  end
end
