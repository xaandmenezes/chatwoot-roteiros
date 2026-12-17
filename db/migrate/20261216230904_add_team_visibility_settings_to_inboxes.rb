class AddTeamVisibilitySettingsToInboxes < ActiveRecord::Migration[8.1]
  def change
    add_column :inboxes, :default_team_id, :bigint unless column_exists?(:inboxes, :default_team_id)
    unless column_exists?(:inboxes, :restrict_visibility_by_team)
      add_column :inboxes, :restrict_visibility_by_team, :boolean, default: false, null: false
    end

    add_index :inboxes, :default_team_id unless index_exists?(:inboxes, :default_team_id)

    return if index_exists?(
      :conversations,
      [:account_id, :inbox_id, :team_id, :status],
      name: 'idx_conversations_account_inbox_team_status'
    )

    add_index :conversations,
              [:account_id, :inbox_id, :team_id, :status],
              name: 'idx_conversations_account_inbox_team_status'
  end
end
