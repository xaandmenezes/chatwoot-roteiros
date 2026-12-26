class AddSharedAccessToConversationParticipants < ActiveRecord::Migration[8.1]
  def change
    unless column_exists?(:conversation_participants, :shared_access)
      add_column :conversation_participants, :shared_access, :boolean, default: false, null: false
    end

    unless index_exists?(:conversation_participants, [:account_id, :user_id, :conversation_id], name: 'idx_conv_participants_shared_access_user')
      add_index :conversation_participants,
                [:account_id, :user_id, :conversation_id],
                where: 'shared_access = TRUE',
                name: 'idx_conv_participants_shared_access_user'
    end

    return if index_exists?(:conversation_participants, [:conversation_id, :user_id], name: 'idx_conv_participants_shared_access_conv')

    add_index :conversation_participants,
              [:conversation_id, :user_id],
              where: 'shared_access = TRUE',
              name: 'idx_conv_participants_shared_access_conv'
  end
end
