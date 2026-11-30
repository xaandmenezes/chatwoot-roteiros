require 'rails_helper'

RSpec.describe Psr::ApplyTextAttributionJob do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999@s.whatsapp.net') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox) }

  it 'exits immediately with zero DB queries when PSR_ATTRIBUTION_ENABLED is not true' do
    allow(Message).to receive(:find_by)

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      described_class.perform_now(123)
    end

    expect(Message).not_to have_received(:find_by)
  end

  it 'applies attribution_rule (85) for eligible incoming API messages matching CTWA or phrase rules' do
    message = create(:message, account: account, inbox: inbox, conversation: conversation,
                               message_type: :incoming, content: 'Olá, vim pelo Site!')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(message.id)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr).to be_present
    expect(attr.resolution_method).to eq('attribution_rule')
    expect(attr.confidence).to eq(85)
    expect(attr.origin_label).to eq('Site')
    expect(attr.utm_source).to eq('site')
    expect(attr.utm_medium).to eq('website')
    expect(attr.message_at).to be_within(1.second).of(message.created_at)
  end

  it 'does not overwrite higher-confidence ad_payload (95) or ref_code (99) attribution' do
    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      attributes: { origin_channel: 'meta_ads', ad_id: 'ad-95' }
    )
    message = create(:message, account: account, inbox: inbox, conversation: conversation,
                               message_type: :incoming, content: 'Olá *LAL-CAR*')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(message.id)
    end

    attr = conversation.reload.psr_conversation_attribution
    expect(attr.resolution_method).to eq('ad_payload')
    expect(attr.confidence).to eq(95)
    expect(attr.ad_id).to eq('ad-95')
  end

  it 'skips private, outgoing, historical_import, group, and ref_code messages' do
    private_msg = create(:message, account: account, inbox: inbox, conversation: conversation,
                                   message_type: :incoming, private: true, content: 'vim pelo Site')
    outgoing_msg = create(:message, account: account, inbox: inbox, conversation: conversation,
                                    message_type: :outgoing, content: 'vim pelo Site')
    historical_msg = create(:message, account: account, inbox: inbox, conversation: conversation,
                                      message_type: :incoming, content: 'vim pelo Site',
                                      additional_attributes: { ryze_historical_sync: true })
    ref_msg = create(:message, account: account, inbox: inbox, conversation: conversation,
                               message_type: :incoming, content: 'vim pelo Site (ref: ABCD12)')

    group_contact = create(:contact, account: account, identifier: '120363001@g.us')
    group_ci = create(:contact_inbox, contact: group_contact, inbox: inbox, source_id: '120363001@g.us')
    group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, contact_inbox: group_ci)
    group_msg = create(:message, account: account, inbox: inbox, conversation: group_conv,
                                 message_type: :incoming, content: 'vim pelo Site')

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      [private_msg, outgoing_msg, historical_msg, ref_msg, group_msg].each do |msg|
        described_class.perform_now(msg.id)
      end
    end

    expect(conversation.reload.psr_conversation_attribution).to be_nil
    expect(group_conv.reload.psr_conversation_attribution).to be_nil
  end
end
