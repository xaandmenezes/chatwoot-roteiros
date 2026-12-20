require 'rails_helper'

RSpec.describe Psr::ApplyRefCodeAttributionJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox) }
  let(:message) { create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming) }

  after { Redis::Alfred.delete("PSR_ATTRIBUTION_DEFS:#{account.id}:v1") }

  it 'exits immediately with zero DB queries when PSR_ATTRIBUTION_ENABLED is not true' do
    allow(Message).to receive(:find_by)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      described_class.perform_now(message.id, 'ABCD12')
    end

    expect(Message).not_to have_received(:find_by)
  end

  it 'applies tracked_link attribution and label for incoming non-group API messages' do
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(message.id, 'promo26')
    end

    expect(contact.reload.custom_attributes).to include(
      'lead_origin_channel' => 'tracked_link',
      'lead_ref_code' => 'PROMO26'
    )
    expect(contact.label_list).to include('link-rastreado')
    expect(conversation.reload.custom_attributes).to include(
      'session_origin_channel' => 'tracked_link',
      'session_ref_code' => 'PROMO26'
    )
    expect(conversation.label_list).to include('link-rastreado')
    expect(conversation.psr_conversation_attribution).to have_attributes(
      resolution_method: 'ref_code',
      confidence: 99,
      origin_channel: 'tracked_link',
      ref_code: 'PROMO26'
    )
  end

  it 'enqueues the track_psr enrichment job after a successful attribution' do
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        described_class.perform_now(message.id, 'promo26')
      end.to have_enqueued_job(Psr::EnrichRefCodeJob)
        .with(contact.id, conversation.id, 'PROMO26', message.created_at.utc.iso8601)
        .on_queue('default')
    end
  end

  it 'skips group conversations, private notes, and outgoing messages' do
    group_contact = create(:contact, account: account, identifier: '120363001@g.us')
    group_ci = create(:contact_inbox, contact: group_contact, inbox: inbox, source_id: '120363001@g.us')
    group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, contact_inbox: group_ci)
    group_msg = create(:message, account: account, inbox: inbox, conversation: group_conv, message_type: :incoming)
    private_msg = create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, private: true)
    outgoing_msg = create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(group_msg.id, 'ABCD12')
      described_class.perform_now(private_msg.id, 'ABCD12')
      described_class.perform_now(outgoing_msg.id, 'ABCD12')
    end

    expect(group_contact.reload.custom_attributes).to be_blank
    expect(contact.reload.custom_attributes).to be_blank
    expect(Psr::EnrichRefCodeJob).not_to have_been_enqueued
  end

  it 'uses provisional confidence 90 when TrackClient is enabled so unverified codes do not beat CTWA ads' do
    with_modified_env(
      PSR_ATTRIBUTION_ENABLED: 'true',
      TRACK_PSR_API_URL: 'https://track.example.test',
      TRACK_PSR_API_TOKEN: 'secret-token'
    ) do
      described_class.perform_now(message.id, 'promo26')
    end

    expect(conversation.reload.psr_conversation_attribution).to have_attributes(
      resolution_method: 'ref_code',
      confidence: 90,
      ref_code: 'PROMO26'
    )
    expect(conversation.psr_conversation_attribution.evidence).to include('ref_code_verified' => false)
  end

  it 'preserves an earlier CTWA ad_payload attribution and legacy session attrs when a tracked link arrives later' do
    earlier_time = message.created_at - 2.hours
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-original' })
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ad_payload',
      confidence: 95,
      origin_channel: 'meta_ads',
      origin_label: 'Meta Ads',
      ad_id: 'ad-original',
      message_at: earlier_time
    )

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      expect do
        described_class.perform_now(message.id, 'promo26')
      end.to have_enqueued_job(Psr::EnrichRefCodeJob)
        .with(contact.id, conversation.id, 'PROMO26', message.created_at.utc.iso8601)
    end

    expect(conversation.reload.custom_attributes).to eq(
      'session_origin_channel' => 'meta_ads',
      'session_ad_id' => 'ad-original'
    )
    expect(conversation.psr_conversation_attribution).to have_attributes(
      resolution_method: 'ad_payload',
      ad_id: 'ad-original'
    )
  end

  it 'preserves earlier ad_payload end-to-end across ApplyRefCodeAttributionJob and EnrichRefCodeJob with subsequent ref and touch note' do
    earlier_time = message.created_at - 2.hours
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-original' })
    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ad_payload',
      confidence: 95,
      origin_channel: 'meta_ads',
      origin_label: 'Meta Ads',
      ad_id: 'ad-original',
      message_at: earlier_time
    )
    track_response = {
      'found' => true,
      'ref_code' => 'PROMO26',
      'clicked_at' => (message.created_at - 1.minute).utc.iso8601,
      'source' => 'instagram',
      'medium' => 'bio',
      'route' => { 'id' => 3, 'name' => 'Instagram Bio', 'slug' => 'root' }
    }
    allow(Psr::TrackClient).to receive(:new).and_return(instance_double(Psr::TrackClient, ref_code: track_response))

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(message.id, 'promo26')
      Psr::EnrichRefCodeJob.perform_now(contact.id, conversation.id, 'PROMO26', message.created_at.utc.iso8601)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to have_attributes(resolution_method: 'ad_payload', confidence: 95, ad_id: 'ad-original')
    expect(attr.evidence).to include('subsequent_ref_code' => 'PROMO26', 'ad_conflict' => true)
    expect(conversation.custom_attributes).to eq('session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-original')
    expect(contact.notes.last&.content).to include('Origem do contato:', '[psr:')
  end
end
