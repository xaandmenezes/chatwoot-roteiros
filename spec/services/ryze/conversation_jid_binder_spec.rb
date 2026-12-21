require 'rails_helper'

RSpec.describe Ryze::ConversationJidBinder do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).reload.inbox }
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:lid) { '100200300400500@lid' }
  let(:contact) { create(:contact, account: account, phone_number: '+5511999999999') }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999') }

  around do |example|
    with_modified_env(
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_INSTANCE_NAME: 'psr-test',
      RYZE_DIRECT_INBOX_ENABLED: 'true',
      RYZE_HISTORY_BINDING_SECRET: 'test-only-binding-secret'
    ) { example.run }
  end

  def build_event(chat:, source_id: 'WA-MSG-1', direction: 'incoming')
    params = ActionController::Parameters.new(
      event: 'message.exchange',
      instanceData: { instance: 'psr-test' },
      data: {
        id: source_id,
        direction: direction,
        chat: chat,
        message: { type: 'text', content: 'Oi' }
      }
    )
    Ryze::WebhookEvent.new(params)
  end

  it 'heals missing whatsapp_jid preferring @s.whatsapp.net over @lid without granting history binding' do
    conversation = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      additional_attributes: { 'umbler_historical_import' => true }
    )
    event = build_event(chat: { jid: jid, lid: lid, type: 'private' })

    expect(described_class.new(inbox: inbox, event: event).perform).to be(true)
    expect(conversation.reload.additional_attributes).to eq(
      'umbler_historical_import' => true,
      'whatsapp_jid' => jid
    )
    expect(Ryze::HistoryBinding.verified?(conversation)).to be(false)
  end

  it 'binds @lid when no @s.whatsapp.net identifier is present' do
    lid_contact = create(:contact, account: account, identifier: lid)
    lid_contact_inbox = create(:contact_inbox, contact: lid_contact, inbox: inbox, source_id: lid)
    conversation = create(:conversation, account: account, inbox: inbox, contact: lid_contact, contact_inbox: lid_contact_inbox)
    event = build_event(chat: { jid: '', lid: lid, type: 'private' })

    expect(described_class.new(inbox: inbox, event: event).perform).to be(true)
    expect(conversation.reload.additional_attributes).to eq('whatsapp_jid' => lid)
  end

  it 'skips when another conversation in the same inbox already owns either JID alias' do
    existing = create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => lid })
    target = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    create(:message, account: account, inbox: inbox, conversation: target, message_type: :incoming, source_id: 'WA-DEDUP-1')
    event = build_event(chat: { jid: jid, lid: lid, type: 'private' }, source_id: 'WA-DEDUP-1')

    expect(described_class.new(inbox: inbox, event: event).perform).to be(false)
    expect(target.reload.additional_attributes['whatsapp_jid']).to be_nil
    expect(existing.reload.additional_attributes['whatsapp_jid']).to eq(lid)
  end

  it 'does not overwrite an existing whatsapp_jid on the resolved conversation' do
    conversation = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      additional_attributes: { 'whatsapp_jid' => lid }
    )
    event = build_event(chat: { jid: jid, lid: lid, type: 'private' })

    expect(described_class.new(inbox: inbox, event: event).perform).to be(false)
    expect(conversation.reload.additional_attributes['whatsapp_jid']).to eq(lid)
  end

  it 'ignores group events, non-RYZE_INBOX_ID inboxes, and non-API inboxes' do
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    group_event = build_event(chat: { jid: '120363012345678901@g.us', type: 'group' })
    direct_event = build_event(chat: { jid: jid, type: 'private' })

    other_inbox = create(:channel_api, account: account).reload.inbox
    sms_inbox = create(:inbox, account: account)

    expect(described_class.new(inbox: inbox, event: group_event).perform).to be(false)
    expect(described_class.new(inbox: other_inbox, event: direct_event).perform).to be(false)
    expect(described_class.new(inbox: sms_inbox, event: direct_event).perform).to be(false)
    expect(conversation.reload.additional_attributes['whatsapp_jid']).to be_nil
  end

  it 'ignores ambiguous contacts and invalid JIDs' do
    create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    duplicate_contact = create(:contact, account: account, phone_number: '+5511999999999')
    create(:contact_inbox, contact: duplicate_contact, inbox: inbox, source_id: 'legacy-dup')

    ambiguous_event = build_event(chat: { jid: jid, type: 'private' })
    invalid_event = build_event(chat: { jid: '123@s.whatsapp.net', type: 'private' })

    expect(described_class.new(inbox: inbox, event: ambiguous_event).perform).to be(false)
    expect(described_class.new(inbox: inbox, event: invalid_event).perform).to be(false)
  end
end
