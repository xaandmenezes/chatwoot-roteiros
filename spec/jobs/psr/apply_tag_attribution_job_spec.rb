require 'rails_helper'

RSpec.describe Psr::ApplyTagAttributionJob do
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

  it 'applies tag_map (55) when conversation has canonical origin label and no existing attribution' do
    conversation.update_labels(['google-ads'])

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(conversation.id)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to be_present
    expect(attr.resolution_method).to eq('tag_map')
    expect(attr.confidence).to eq(55)
    expect(attr.origin_label).to eq('Google Ads')
    expect(attr.origin_channel).to eq('google_ads')
    expect(attr.utm_source).to eq('google')
    expect(attr.utm_medium).to eq('cpc')
  end

  it 'never overwrites existing attribution at any tier (55/65/85/95/99)' do
    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'temporal_window',
      attributes: { origin_channel: 'tracked_link', utm_source: 'instagram' }
    )
    conversation.update_labels(['meta-ads'])

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(conversation.id)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr.resolution_method).to eq('temporal_window')
    expect(attr.confidence).to eq(65)
  end

  it 'upgrades unverified ref_code attributions (confidence < 55) to tag_map (55)' do
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: 50,
      origin_channel: 'tracked_link',
      origin_label: 'Link rastreado',
      ref_code: 'UNVER1',
      evidence: { 'layer' => 'ref_code', 'ref_code' => 'UNVER1', 'track_psr_checked' => true, 'ref_code_verified' => false }
    )
    conversation.update_labels(['google-ads'])

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(conversation.id)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(resolution_method: 'tag_map', confidence: 55, origin_label: 'Google Ads')
  end

  it 'skips group conversations and conversations without matching origin labels' do
    group_contact = create(:contact, account: account, identifier: '120363002@g.us')
    group_ci = create(:contact_inbox, contact: group_contact, inbox: inbox, source_id: '120363002@g.us')
    group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, contact_inbox: group_ci)
    group_conv.update_labels(['meta-ads'])
    conversation.update_labels(['vip'])

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(group_conv.id)
      described_class.perform_now(conversation.id)
    end

    expect(group_conv.reload.psr_conversation_attribution).to be_nil
    expect(conversation.reload.psr_conversation_attribution).to be_nil
  end
end
