require 'rails_helper'

RSpec.describe Psr::SyncConversationLabelsJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }

  it 'exits immediately with zero DB queries when PSR_ATTRIBUTION_ENABLED is not true' do
    allow(Conversation).to receive(:find_by)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      described_class.perform_now(conversation.id)
    end

    expect(Conversation).not_to have_received(:find_by)
  end

  it 'syncs stage transitions and label metadata when enabled' do
    stage = Psr::FunnelStage.create!(account: account, name: 'Em Orçamento', role: 'open_quote', label_titles: ['em-orcamento'])
    Psr::LabelMapping.create!(account: account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Caraíva')
    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: { ref_code: 'CAR1' }
    )
    conversation.update_labels(%w[em-orcamento caraiva])

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(conversation.id)
    end

    expect(conversation.psr_stage_transitions.active.pluck(:stage_id)).to eq([stage.id])
    expect(conversation.reload.psr_conversation_attribution.passeio).to eq('Caraíva')
  end

  describe 'Conversation label commit hook' do
    it 'enqueues SyncConversationLabelsJob only when enabled and labels actually change' do
      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
        expect do
          conversation.update_labels(['em-orcamento'])
        end.not_to have_enqueued_job(described_class)
      end

      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        expect do
          conversation.update!(priority: :high)
        end.not_to have_enqueued_job(described_class)

        expect do
          conversation.update_labels(%w[em-orcamento caraiva])
        end.to have_enqueued_job(described_class).with(conversation.id)

        clear_enqueued_jobs

        expect do
          conversation.add_labels(['dez-2026'])
        end.to have_enqueued_job(described_class).with(conversation.id)
      end
    end
  end
end
