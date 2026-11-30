class CreatePsrConversationAttributions < ActiveRecord::Migration[8.1]
  def change
    create_table :psr_conversation_attributions do |t|
      add_core_columns(t)
      add_origin_columns(t)
      add_touch_columns(t)
      t.jsonb :evidence, default: {}, null: false
      t.timestamps
      add_attribution_indexes(t)
    end
  end

  private

  def add_core_columns(table)
    table.bigint :account_id, null: false
    table.bigint :conversation_id, null: false
    table.bigint :contact_id
    table.string :resolution_method, null: false
    table.integer :confidence, null: false
    table.string :origin_channel
    table.string :origin_label
    table.string :route_name
    table.string :route_slug
    table.string :ref_code
  end

  def add_origin_columns(table)
    table.string :utm_source
    table.string :utm_medium
    table.string :utm_campaign
    table.string :campaign_label
    table.string :utm_content
    table.string :content_label
    table.string :passeio
    table.string :travel_month
    table.string :landing_path
    table.string :referrer
    table.string :ad_id
    table.string :ctwa_clid
    table.string :ad_url
    table.string :ad_title
  end

  def add_touch_columns(table)
    table.boolean :sticky_hit, default: false, null: false
    table.datetime :clicked_at
    table.datetime :message_at
    table.integer :click_to_message_seconds
    table.string :first_touch_source
    table.string :first_touch_medium
    table.string :first_touch_campaign
    table.string :first_touch_referrer
    table.string :first_touch_landing_path
    table.datetime :first_touch_at
  end

  def add_attribution_indexes(table)
    table.index [:account_id, :conversation_id], unique: true
    table.index :conversation_id, unique: true
    table.index [:account_id, :resolution_method]
    table.index [:account_id, :origin_label]
    table.index [:account_id, :passeio]
    table.index [:account_id, :travel_month]
    table.index :ref_code
  end
end
