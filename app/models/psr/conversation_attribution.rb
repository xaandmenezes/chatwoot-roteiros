# == Schema Information
#
# Table name: psr_conversation_attributions
#
#  id                       :bigint           not null, primary key
#  ad_title                 :string
#  ad_url                   :string
#  campaign_label           :string
#  click_to_message_seconds :integer
#  clicked_at               :datetime
#  confidence               :integer          not null
#  content_label            :string
#  ctwa_clid                :string
#  evidence                 :jsonb            not null
#  first_touch_at           :datetime
#  first_touch_campaign     :string
#  first_touch_landing_path :string
#  first_touch_medium       :string
#  first_touch_referrer     :string
#  first_touch_source       :string
#  landing_path             :string
#  message_at               :datetime
#  origin_channel           :string
#  origin_label             :string
#  passeio                  :string
#  ref_code                 :string
#  referrer                 :string
#  resolution_method        :string           not null
#  route_name               :string
#  route_slug               :string
#  sticky_hit               :boolean          default(FALSE), not null
#  travel_month             :string
#  utm_campaign             :string
#  utm_content              :string
#  utm_medium               :string
#  utm_source               :string
#  created_at               :datetime         not null
#  updated_at               :datetime         not null
#  account_id               :bigint           not null
#  ad_id                    :string
#  contact_id               :bigint
#  conversation_id          :bigint           not null
#
# Indexes
#
#  idx_on_account_id_conversation_id_b7c6a47ee4                   (account_id,conversation_id) UNIQUE
#  idx_on_account_id_origin_label_283cdad6a5                      (account_id,origin_label)
#  idx_on_account_id_resolution_method_0308972e7d                 (account_id,resolution_method)
#  idx_on_account_id_travel_month_0f48be8736                      (account_id,travel_month)
#  index_psr_conversation_attributions_on_account_id_and_passeio  (account_id,passeio)
#  index_psr_conversation_attributions_on_conversation_id         (conversation_id) UNIQUE
#  index_psr_conversation_attributions_on_ref_code                (ref_code)
#
class Psr::ConversationAttribution < ApplicationRecord
  self.table_name = 'psr_conversation_attributions'

  CONFIDENCE_BY_METHOD = {
    'ref_code' => 99,
    'ad_payload' => 95,
    'attribution_rule' => 85,
    'temporal_window' => 65,
    'tag_map' => 55
  }.freeze

  belongs_to :account
  belongs_to :conversation
  belongs_to :contact, optional: true

  before_validation :sync_conversation_relations

  validates :account_id, presence: true
  validates :conversation_id, presence: true, uniqueness: true
  validates :resolution_method, presence: true, inclusion: { in: CONFIDENCE_BY_METHOD.keys }
  validates :confidence, presence: true,
                         numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 100 }
  validates :sticky_hit, inclusion: { in: [true, false] }

  private

  def sync_conversation_relations
    return unless conversation

    self.account_id ||= conversation.account_id
    self.contact_id ||= conversation.contact_id
  end
end
