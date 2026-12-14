module Psr::AccountAssociations
  extend ActiveSupport::Concern

  included do
    has_many :psr_funnel_stages, class_name: 'Psr::FunnelStage', dependent: :destroy
    has_many :psr_label_mappings, class_name: 'Psr::LabelMapping', dependent: :destroy
    has_many :psr_conversation_stage_transitions, class_name: 'Psr::ConversationStageTransition', dependent: :destroy
    has_many :psr_sales_tasks, class_name: 'Psr::SalesTask', dependent: :destroy
    has_many :psr_conversation_recaps, class_name: 'Psr::ConversationRecap', dependent: :destroy, inverse_of: :account
  end
end
