class CreateScheduledMessages < ActiveRecord::Migration[8.1]
  def change
    create_table :scheduled_messages do |t|
      add_payload_columns(t)
      add_lifecycle_columns(t)
      add_association_columns(t)
      t.timestamps
    end

    add_scheduled_messages_indexes
  end

  private

  def add_payload_columns(table)
    table.text :content
    table.jsonb :template_params, default: {}, null: false
    table.datetime :scheduled_at
    table.integer :status, default: 0, null: false
    table.boolean :hold_on_reply, default: true, null: false
    table.string :timezone, default: 'UTC', null: false
  end

  def add_lifecycle_columns(table)
    table.integer :attempts_count, default: 0, null: false
    table.datetime :processing_started_at
    table.datetime :sent_at
    table.datetime :failed_at
    table.datetime :held_at
    table.datetime :cancelled_at
    table.text :failure_reason
    table.string :status_reason
    table.datetime :next_occurrence_created_at
  end

  def add_association_columns(table)
    table.bigint :account_id, null: false
    table.bigint :conversation_id, null: false
    table.bigint :inbox_id, null: false
    table.references :author, null: true, polymorphic: true
    table.bigint :message_id
    table.bigint :recurring_scheduled_message_id
    table.bigint :held_by_message_id
  end

  def add_scheduled_messages_indexes
    add_index :scheduled_messages, :account_id
    add_index :scheduled_messages, :conversation_id
    add_index :scheduled_messages, :inbox_id
    add_index :scheduled_messages, :recurring_scheduled_message_id
    add_index :scheduled_messages, [:account_id, :conversation_id, :status], name: 'idx_sched_msgs_account_conv_status'
    add_index :scheduled_messages, [:conversation_id, :scheduled_at], name: 'idx_sched_msgs_conv_scheduled_at'
    add_index :scheduled_messages, [:status, :scheduled_at], name: 'idx_sched_msgs_status_scheduled_at'
    add_index :scheduled_messages, [:conversation_id, :status, :hold_on_reply, :scheduled_at], name: 'idx_sched_msgs_hold_lookup'
    add_index :scheduled_messages, [:recurring_scheduled_message_id, :status], name: 'idx_sched_msgs_recurring_status'
    add_index :scheduled_messages, [:message_id], unique: true, where: 'message_id IS NOT NULL', name: 'idx_sched_msgs_unique_message_id'
    add_index :scheduled_messages,
              [:recurring_scheduled_message_id],
              unique: true,
              where: 'recurring_scheduled_message_id IS NOT NULL AND status IN (1, 2)',
              name: 'idx_sched_msgs_one_active_per_series'
  end
end
