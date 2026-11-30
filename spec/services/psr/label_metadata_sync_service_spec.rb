require 'rails_helper'

RSpec.describe Psr::LabelMetadataSyncService do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }

  before do
    Psr::LabelMapping.create!(
      account: account,
      label_title: 'caraiva',
      mapping_type: 'passeio',
      canonical_value: 'Caraíva',
      active: true
    )
    Psr::LabelMapping.create!(
      account: account,
      label_title: 'dez-2026',
      mapping_type: 'travel_month',
      canonical_value: '2026-12',
      active: true
    )
    Psr::LabelMapping.create!(
      account: account,
      label_title: 'inativo',
      mapping_type: 'passeio',
      canonical_value: 'Ignorado',
      active: false
    )
  end

  it 'applies active passeio and travel_month mappings without altering confidence or resolution_method' do
    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: { ref_code: 'REF1', origin_channel: 'tracked_link' }
    )
    conversation.update_labels(%w[caraiva dez-2026 inativo])

    described_class.call(conversation: conversation)

    attr = conversation.reload.psr_conversation_attribution
    expect(attr.passeio).to eq('Caraíva')
    expect(attr.travel_month).to eq('2026-12')
    expect(attr.resolution_method).to eq('ref_code')
    expect(attr.confidence).to eq(99)
  end

  it 'enqueues Psr::ApplyTagAttributionJob when unattributed and an origin mapping matches' do
    Psr::LabelMapping.create!(
      account: account,
      label_title: 'parceiro-vip',
      mapping_type: 'origin',
      canonical_value: 'Parceiro VIP',
      origin_channel: 'parceria',
      active: true
    )
    conversation.update_labels(%w[parceiro-vip caraiva])

    expect do
      described_class.call(conversation: conversation)
    end.to have_enqueued_job(Psr::ApplyTagAttributionJob).with(conversation.id)
  end

  it 'does not enqueue Psr::ApplyTagAttributionJob when already attributed or for group conversations' do
    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'tag_map',
      attributes: { origin_channel: 'instagram', origin_label: 'Instagram' }
    )
    conversation.update_labels(['google-ads'])

    expect do
      described_class.call(conversation: conversation)
    end.not_to have_enqueued_job(Psr::ApplyTagAttributionJob)

    group_contact = create(:contact, account: account, identifier: '120363099@g.us')
    group_ci = create(:contact_inbox, contact: group_contact, inbox: inbox, source_id: '120363099@g.us')
    group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, contact_inbox: group_ci)
    group_conv.update_labels(['google-ads'])

    expect do
      described_class.call(conversation: group_conv)
    end.not_to have_enqueued_job(Psr::ApplyTagAttributionJob)
  end
end
