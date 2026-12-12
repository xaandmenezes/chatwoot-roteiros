class AddPsrFunnelStageIdToConversations < ActiveRecord::Migration[8.1]
  def change
    add_column :conversations, :psr_funnel_stage_id, :bigint
    add_index :conversations, [:account_id, :psr_funnel_stage_id],
              name: 'index_conversations_on_account_id_and_psr_funnel_stage_id'
    add_foreign_key :conversations, :psr_funnel_stages, column: :psr_funnel_stage_id, on_delete: :nullify
  end
end
