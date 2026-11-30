require 'rails_helper'

RSpec.describe Psr::LeadAttributionService do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox) }
  let(:message) { create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming) }
  let(:attribution) do
    {
      origin_channel: 'meta_ads',
      origin_source: 'instagram',
      origin_medium: 'cpc',
      origin_campaign: 'Seguro Viagem',
      origin_content: 'ad-123',
      ctwa_clid: 'ctwa-abc',
      ad_id: 'ad-123',
      ad_url: 'https://instagram.com/p/abc',
      touched_at: '2026-11-29T20:00:00Z'
    }
  end
  let(:referral) do
    {
      'source_url' => 'https://instagram.com/p/abc',
      'source_type' => 'ad',
      'headline' => 'Seguro Viagem',
      'ctwa_clid' => 'ctwa-abc'
    }
  end

  after { Redis::Alfred.delete("PSR_ATTRIBUTION_DEFS:#{account.id}:v1") }

  it 'creates definitions once, sets first-touch contact, session conversation, message referral, and labels' do
    expect do
      described_class.new(
        contact: contact,
        conversation: conversation,
        message: message,
        attribution: attribution,
        referral: referral
      ).perform
    end.to change(CustomAttributeDefinition, :count).by(18)

    expect(contact.reload.custom_attributes).to include(
      'lead_origin_channel' => 'meta_ads',
      'lead_origin_source' => 'instagram',
      'lead_ad_id' => 'ad-123',
      'lead_first_touch_at' => '2026-11-29T20:00:00Z'
    )
    expect(contact.label_list).to include('meta-ads')
    expect(conversation.reload.custom_attributes).to include('session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-123')
    expect(conversation.additional_attributes['referral']).to eq(referral)
    expect(conversation.label_list).to include('meta-ads')
    expect(message.reload.content_attributes['referral']).to eq(referral)
  end

  it 'preserves first-touch on contact while updating session on a new tracked_link touch' do
    described_class.new(contact: contact, conversation: conversation, attribution: attribution).perform

    second_touch = { origin_channel: 'tracked_link', ref_code: 'PROMO20', touched_at: '2026-11-30T10:00:00Z' }
    expect do
      described_class.new(contact: contact, conversation: conversation, attribution: second_touch).perform
    end.not_to change(CustomAttributeDefinition, :count)

    expect(contact.reload.custom_attributes).to include('lead_origin_channel' => 'meta_ads', 'lead_ad_id' => 'ad-123')
    expect(contact.label_list).to eq(['meta-ads'])
    expect(conversation.reload.custom_attributes).to include('session_origin_channel' => 'tracked_link', 'session_ref_code' => 'PROMO20')
    expect(conversation.custom_attributes).not_to have_key('session_ad_id')
    expect(conversation.label_list).to match_array(%w[meta-ads link-rastreado])
  end

  it 'is idempotent on replay and truncates values longer than 500 chars' do
    long_campaign = 'A' * 650
    long_attr = attribution.merge(origin_campaign: long_campaign)

    allow(Rails.configuration.dispatcher).to receive(:dispatch)
    described_class.new(contact: contact, conversation: conversation, message: message, attribution: long_attr, referral: referral).perform
    described_class.new(contact: contact, conversation: conversation, message: message, attribution: long_attr, referral: referral).perform

    expect(contact.reload.custom_attributes['lead_origin_campaign'].length).to eq(500)
    expect(conversation.reload.custom_attributes['session_origin_campaign'].length).to eq(500)
    expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
      Events::Types::MESSAGE_UPDATED, anything, hash_including(message: message)
    ).once
  end

  it 'dispatches CONVERSATION_UPDATED when referral is added to conversation additional_attributes' do
    allow(Rails.configuration.dispatcher).to receive(:dispatch)

    described_class.new(contact: contact, conversation: conversation, attribution: attribution, referral: referral).perform

    expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
      Events::Types::CONVERSATION_UPDATED, anything, hash_including(conversation: conversation)
    ).at_least(:once)
  end

  it 'updates session attribution for a subsequent meta_ads touch without ad_id or ctwa_clid' do
    first_url_touch = { origin_channel: 'meta_ads', origin_source: 'instagram', origin_campaign: 'Campanha A' }
    second_url_touch = { origin_channel: 'meta_ads', origin_source: 'facebook', origin_campaign: 'Campanha B' }

    described_class.new(contact: contact, conversation: conversation, attribution: first_url_touch).perform
    described_class.new(contact: contact, conversation: conversation, attribution: second_url_touch).perform

    expect(conversation.reload.custom_attributes).to include(
      'session_origin_source' => 'facebook',
      'session_origin_campaign' => 'Campanha B'
    )
  end
end
