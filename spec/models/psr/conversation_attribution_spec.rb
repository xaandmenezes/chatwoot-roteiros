require 'rails_helper'

RSpec.describe Psr::ConversationAttribution do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }

  describe 'CONFIDENCE_BY_METHOD' do
    it 'defines the deterministic 5-layer confidence hierarchy' do
      expect(described_class::CONFIDENCE_BY_METHOD).to eq(
        'ref_code' => 99,
        'ad_payload' => 95,
        'attribution_rule' => 85,
        'temporal_window' => 65,
        'tag_map' => 55
      )
    end
  end

  describe 'validations and associations' do
    it 'syncs account_id and contact_id from the conversation before validation' do
      record = described_class.create!(
        conversation: conversation,
        resolution_method: 'ref_code',
        confidence: 99
      )

      expect(record.account_id).to eq(conversation.account_id)
      expect(record.contact_id).to eq(conversation.contact_id)
      expect(conversation.reload.psr_conversation_attribution).to eq(record)
    end

    it 'rejects unsupported resolution methods, invalid confidence, and duplicate conversations' do
      described_class.create!(conversation: conversation, resolution_method: 'tag_map', confidence: 55)

      duplicate = described_class.new(conversation: conversation, resolution_method: 'tag_map', confidence: 55)
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:conversation_id]).to be_present

      invalid_method = described_class.new(conversation: create(:conversation, account: account), resolution_method: 'unknown', confidence: 50)
      expect(invalid_method).not_to be_valid
      expect(invalid_method.errors[:resolution_method]).to be_present

      invalid_confidence = described_class.new(conversation: create(:conversation, account: account), resolution_method: 'ref_code', confidence: 101)
      expect(invalid_confidence).not_to be_valid
      expect(invalid_confidence.errors[:confidence]).to be_present
    end

    it 'is destroyed when the conversation is destroyed' do
      described_class.create!(conversation: conversation, resolution_method: 'ref_code', confidence: 99)

      expect { conversation.destroy! }.to change(described_class, :count).by(-1)
    end
  end
end
