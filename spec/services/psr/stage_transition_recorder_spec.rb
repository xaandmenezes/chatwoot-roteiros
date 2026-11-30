require 'rails_helper'

RSpec.describe Psr::StageTransitionRecorder do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let!(:lead_stage) do
    Psr::FunnelStage.create!(account: account, name: 'Lead', role: 'lead', position: 0, label_titles: ['novo-lead'])
  end
  let!(:quote_stage) do
    Psr::FunnelStage.create!(account: account, name: 'Em Orçamento', role: 'open_quote', position: 1, label_titles: ['em-orcamento'])
  end

  before do
    Psr::FunnelStage.create!(account: account, name: 'Arquivado', role: 'other', position: 2, label_titles: ['arquivado'], active: false)
  end

  describe '.sync_labels' do
    it 'opens active transitions for newly matched stages and is idempotent on repeat sync' do
      t1 = Time.zone.parse('2026-11-30 10:00:00 UTC')
      described_class.sync_labels(conversation: conversation, current_labels: %w[novo-lead arquivado], occurred_at: t1)

      transitions = conversation.psr_stage_transitions.chronological
      expect(transitions.count).to eq(1)
      expect(transitions.first).to have_attributes(
        stage_id: lead_stage.id,
        source: 'label',
        trigger_label: 'novo-lead',
        exited_at: nil
      )
      expect(transitions.first.entered_at).to be_within(1.second).of(t1)

      expect do
        described_class.sync_labels(conversation: conversation, current_labels: ['novo-lead'], occurred_at: t1 + 5.minutes)
      end.not_to change(Psr::ConversationStageTransition, :count)
    end

    it 'closes active label transitions for removed stages and preserves viari transitions' do
      t1 = Time.zone.parse('2026-11-30 10:00:00 UTC')
      t2 = Time.zone.parse('2026-11-30 11:00:00 UTC')

      described_class.sync_labels(conversation: conversation, current_labels: ['novo-lead'], occurred_at: t1)
      viari_stage = Psr::FunnelStage.create!(account: account, name: 'Pago', role: 'converted', position: 3)
      described_class.record_external(conversation: conversation, stage: viari_stage, source: 'viari', entered_at: t1)

      described_class.sync_labels(conversation: conversation, current_labels: ['em-orcamento'], occurred_at: t2)

      lead_transition = conversation.psr_stage_transitions.find_by!(stage: lead_stage)
      quote_transition = conversation.psr_stage_transitions.find_by!(stage: quote_stage)
      viari_transition = conversation.psr_stage_transitions.find_by!(stage: viari_stage)

      expect(lead_transition.exited_at).to be_within(1.second).of(t2)
      expect(quote_transition.exited_at).to be_nil
      expect(viari_transition.exited_at).to be_nil

      # Re-adding a previously closed stage opens a new transition
      described_class.sync_labels(conversation: conversation, current_labels: %w[em-orcamento novo-lead], occurred_at: t2 + 10.minutes)
      expect(conversation.psr_stage_transitions.where(stage: lead_stage).count).to eq(2)
    end
  end

  describe '.record_external' do
    it 'creates an external transition idempotently and rejects cross-account stages' do
      t1 = Time.zone.parse('2026-11-30 12:00:00 UTC')
      first = described_class.record_external(
        conversation: conversation,
        stage: quote_stage,
        source: 'viari',
        entered_at: t1,
        metadata: { quote_id: 'V-123' }
      )
      second = described_class.record_external(
        conversation: conversation,
        stage: quote_stage,
        source: 'viari',
        entered_at: t1 + 1.minute
      )

      expect(second.id).to eq(first.id)
      expect(first.metadata).to eq('quote_id' => 'V-123')

      other_stage = Psr::FunnelStage.create!(account: create(:account), name: 'External')
      expect do
        described_class.record_external(conversation: conversation, stage: other_stage, source: 'viari')
      end.to raise_error(ActiveRecord::RecordInvalid)
    end
  end
end
