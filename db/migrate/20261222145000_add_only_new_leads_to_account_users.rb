class AddOnlyNewLeadsToAccountUsers < ActiveRecord::Migration[7.1]
  def change
    add_column :account_users, :only_new_leads, :boolean, default: false, null: false
  end
end
