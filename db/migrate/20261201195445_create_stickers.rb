class CreateStickers < ActiveRecord::Migration[8.1]
  def change
    create_table :stickers do |t|
      add_sticker_columns(t)
      t.timestamps
      add_sticker_indexes(t)
    end
  end

  private

  def add_sticker_columns(table)
    table.references :account, type: :integer, null: false, index: false, foreign_key: { on_delete: :cascade }
    table.string :title, null: false
    table.string :category
    table.string :pack_name
    table.string :pack_publisher
    table.boolean :animated, null: false, default: false
    table.integer :width
    table.integer :height
    table.datetime :archived_at
    table.references :created_by, type: :integer, null: true, foreign_key: { to_table: :users, on_delete: :nullify }
    table.references :source_message, type: :integer, null: true, foreign_key: { to_table: :messages, on_delete: :nullify }
  end

  def add_sticker_indexes(table)
    table.index [:account_id, :archived_at]
    table.index [:account_id, :updated_at]
  end
end
