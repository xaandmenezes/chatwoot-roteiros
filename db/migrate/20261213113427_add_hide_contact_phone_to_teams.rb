class AddHideContactPhoneToTeams < ActiveRecord::Migration[8.1]
  def change
    return if column_exists?(:teams, :hide_contact_phone)

    add_column :teams, :hide_contact_phone, :boolean, default: false, null: false
  end
end
