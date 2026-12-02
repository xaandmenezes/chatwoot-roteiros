module InternalChat::AccountAssociations
  extend ActiveSupport::Concern

  included do
    has_many :internal_chat_categories, class_name: 'InternalChat::Category', dependent: :destroy
    has_many :internal_chat_channels, class_name: 'InternalChat::Channel', dependent: :destroy
    has_many :internal_chat_messages, class_name: 'InternalChat::Message', dependent: :destroy
    has_many :internal_chat_drafts, class_name: 'InternalChat::Draft', dependent: :destroy
  end
end
