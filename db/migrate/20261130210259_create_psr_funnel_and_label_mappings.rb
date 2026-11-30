class CreatePsrFunnelAndLabelMappings < ActiveRecord::Migration[8.1]
  def change
    create_funnel_stages_table
    create_label_mappings_table
    create_stage_transitions_table
  end

  private

  def create_funnel_stages_table
    create_table :psr_funnel_stages do |t|
      t.bigint :account_id, null: false
      t.string :name, null: false
      t.string :slug, null: false
      t.string :role, null: false, default: 'other'
      t.integer :position, null: false, default: 0
      t.string :color, null: false, default: '#6366f1'
      t.jsonb :label_titles, null: false, default: []
      t.boolean :active, null: false, default: true
      t.timestamps

      t.index [:account_id, :slug], unique: true
      t.index [:account_id, :position]
      t.index [:account_id, :role]
    end
  end

  def create_label_mappings_table
    create_table :psr_label_mappings do |t|
      t.bigint :account_id, null: false
      t.string :label_title, null: false
      t.string :mapping_type, null: false
      t.string :canonical_value, null: false
      t.string :origin_channel
      t.string :utm_source
      t.string :utm_medium
      t.integer :priority, null: false, default: 10
      t.boolean :active, null: false, default: true
      t.timestamps

      t.index [:account_id, :mapping_type, :label_title], unique: true
      t.index [:account_id, :mapping_type, :active]
    end
  end

  def create_stage_transitions_table
    create_table :psr_conversation_stage_transitions do |t|
      t.bigint :account_id, null: false
      t.bigint :conversation_id, null: false
      t.bigint :stage_id, null: false
      t.string :source, null: false, default: 'label'
      t.string :trigger_label
      t.datetime :entered_at, null: false
      t.datetime :exited_at
      t.jsonb :metadata, null: false, default: {}
      t.timestamps

      t.index [:account_id, :conversation_id, :entered_at]
      t.index [:account_id, :stage_id, :entered_at]
      t.index [:conversation_id, :stage_id, :exited_at]
    end
  end
end
