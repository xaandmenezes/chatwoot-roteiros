class CreatePsrSalesTasks < ActiveRecord::Migration[8.1]
  def change
    create_table :psr_sales_tasks do |t|
      t.bigint :account_id, null: false
      t.bigint :user_id, null: false
      t.bigint :created_by_id
      t.bigint :conversation_id
      t.bigint :contact_id
      t.string :title, null: false
      t.text :description
      t.datetime :due_at, null: false
      t.integer :status, null: false, default: 0
      t.datetime :completed_at
      t.datetime :notified_at
      t.jsonb :metadata, null: false, default: {}
      t.timestamps

      t.index [:account_id, :user_id, :status, :due_at], name: 'idx_psr_sales_tasks_user_due'
      t.index [:account_id, :conversation_id, :status, :due_at], name: 'idx_psr_sales_tasks_conv_due'
      t.index [:account_id, :contact_id, :status, :due_at], name: 'idx_psr_sales_tasks_contact_due'
      t.index [:status, :notified_at, :due_at], name: 'idx_psr_sales_tasks_due_notify'
    end
  end
end
