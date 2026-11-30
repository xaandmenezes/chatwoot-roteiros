require 'rails_helper'

RSpec.describe Psr::ConversationStageTransition do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:stage) { create_stage(account, 'Em Orçamento', role: 'open_quote') }

  def create_stage(target_account, name, role: 'other')
    Psr::FunnelStage.create!(account: target_account, name: name, role: role)
  end

  it 'syncs account_id and entered_at from conversation and destroys with conversation' do
    transition = described_class.create!(
      conversation: conversation,
      stage: stage,
      source: 'label',
      trigger_label: 'orcamento'
    )

    expect(transition.account_id).to eq(account.id)
    expect(transition.entered_at).to be_present
    expect(conversation.psr_stage_transitions).to include(transition)

    expect { conversation.destroy! }.to change(described_class, :count).by(-1)
  end

  it 'rejects invalid source and cross-account stages or conversations' do
    invalid_source = described_class.new(conversation: conversation, stage: stage, source: 'webhook')
    expect(invalid_source).not_to be_valid
    expect(invalid_source.errors[:source]).to be_present

    other_account = create(:account)
    other_stage = create_stage(other_account, 'Other')
    cross_account = described_class.new(conversation: conversation, stage: other_stage, source: 'label')
    expect(cross_account).not_to be_valid
    expect(cross_account.errors[:stage_id]).to be_present
  end
end
