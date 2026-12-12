require 'rails_helper'

RSpec.describe Psr::ConversationStageService do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account) }
  let!(:stage_lead) { Psr::FunnelStage.create!(account: account, name: 'Novo Lead', slug: 'novo-lead', role: 'lead', position: 0) }
  let!(:stage_quote) { Psr::FunnelStage.create!(account: account, name: 'Negociação', slug: 'negociacao', role: 'open_quote', position: 1) }
  let!(:inactive_stage) { Psr::FunnelStage.create!(account: account, name: 'Arquivada', slug: 'arquivada', active: false, position: 2) }
  let!(:foreign_stage) { Psr::FunnelStage.create!(account: other_account, name: 'Outro', slug: 'outro', position: 0) }

  describe '#assign_stage!' do
    it 'updates psr_funnel_stage_id and opens a manual transition with actor metadata' do
      service = described_class.new(conversation, actor: agent)
      result = service.assign_stage!(stage_id: stage_lead.id)

      expect(result).to eq(stage_lead)
      expect(conversation.reload.psr_funnel_stage_id).to eq(stage_lead.id)

      transition = conversation.psr_stage_transitions.active.sole
      expect(transition.stage_id).to eq(stage_lead.id)
      expect(transition.source).to eq('manual')
      expect(transition.metadata).to include('actor_id' => agent.id, 'actor_name' => agent.name)
    end

    it 'is idempotent when assigning the already active stage' do
      service = described_class.new(conversation, actor: agent)
      service.assign_stage!(stage_id: stage_lead.id)

      expect do
        service.assign_stage!(stage_id: stage_lead.id)
      end.not_to change(Psr::ConversationStageTransition, :count)
    end

    it 'closes prior active transitions when moving to a new stage' do
      service = described_class.new(conversation, actor: agent)
      service.assign_stage!(stage_id: stage_lead.id)
      first_transition = conversation.psr_stage_transitions.active.sole

      service.assign_stage!(stage_id: stage_quote.id)

      expect(first_transition.reload.exited_at).to be_present
      expect(conversation.reload.psr_funnel_stage_id).to eq(stage_quote.id)
      expect(conversation.psr_stage_transitions.active.sole.stage_id).to eq(stage_quote.id)
    end

    it 'closes active transitions and clears psr_funnel_stage_id when stage_id is blank' do
      service = described_class.new(conversation, actor: agent)
      service.assign_stage!(stage_id: stage_lead.id)

      expect(service.assign_stage!(stage_id: nil)).to be_nil
      expect(conversation.reload.psr_funnel_stage_id).to be_nil
      expect(conversation.psr_stage_transitions.active).to be_empty
    end

    it 'rejects inactive stages and foreign account stages' do
      service = described_class.new(conversation, actor: agent)

      expect { service.assign_stage!(stage_id: inactive_stage.id) }.to raise_error(ActiveRecord::RecordInvalid)
      expect { service.assign_stage!(stage_id: foreign_stage.id) }.to raise_error(ActiveRecord::RecordNotFound)
    end
  end

  describe 'Psr::StageTransitionRecorder synchronization' do
    it 'sets psr_funnel_stage_id when blank without overwriting manual moves' do
      stage_lead.update!(label_titles: ['novo-lead'])
      Psr::StageTransitionRecorder.sync_labels(conversation: conversation, current_labels: ['novo-lead'])

      expect(conversation.reload.psr_funnel_stage_id).to eq(stage_lead.id)

      described_class.new(conversation, actor: agent).assign_stage!(stage_id: stage_quote.id)
      Psr::StageTransitionRecorder.record_external(conversation: conversation, stage: stage_lead, source: 'viari')

      expect(conversation.reload.psr_funnel_stage_id).to eq(stage_quote.id)
    end
  end
end
