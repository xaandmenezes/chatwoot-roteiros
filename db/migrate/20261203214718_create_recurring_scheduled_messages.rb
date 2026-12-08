class CreateRecurringScheduledMessages < ActiveRecord::Migration[8.1]
  def change
    create_recurring_table
    add_recurring_indexes
  end

  private

  def create_recurring_table
    create_table :recurring_scheduled_messages do |t|
      t.text :content
      t.jsonb :template_params, default: {}, null: false
      t.jsonb :recurrence_rule, default: {}, null: false
      t.integer :status, default: 0, null: false
      t.integer :occurrences_sent, default: 0, null: false
      t.boolean :hold_on_reply, default: true, null: false
      t.string :timezone, default: 'UTC', null: false
      t.string :cancellation_reason
      t.datetime :cancelled_at
      t.datetime :completed_at
      t.bigint :account_id, null: false
      t.bigint :conversation_id, null: false
      t.bigint :inbox_id, null: false
      t.references :author, null: true, polymorphic: true
      t.timestamps
    end
  end

  def add_recurring_indexes
    add_index :recurring_scheduled_messages, :account_id
    add_index :recurring_scheduled_messages, :conversation_id
    add_index :recurring_scheduled_messages, :inbox_id
    add_index :recurring_scheduled_messages, [:account_id, :status], name: 'idx_recurring_sched_msgs_account_status'
    add_index :recurring_scheduled_messages, [:conversation_id, :status], name: 'idx_recurring_sched_msgs_conv_status'
    add_index :recurring_scheduled_messages, [:inbox_id, :status], name: 'idx_recurring_sched_msgs_inbox_status'
  end
end
