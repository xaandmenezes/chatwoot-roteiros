class CreateCatalogs < ActiveRecord::Migration[8.1]
  def change
    create_table :catalogs do |t|
      t.string :title, null: false
      t.string :category
      t.text :validity_description
      t.datetime :archived_at
      t.timestamps

      t.index :archived_at
    end
  end
end
