require 'rails_helper'

RSpec.describe Ryze::ConversationResolver do
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:lid) { '100200300400500@lid' }

  it 'resolves conversation and message via source_id first' do
    conversation = create(:conversation, account: account, inbox: inbox)
    message = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      message_type: :incoming,
      private: false,
      source_id: 'ryze-msg-1'
    )

    result = described_class.new(inbox: inbox, chat_ids: [jid], source_id: 'ryze-msg-1').resolve

    expect(result.conversation).to eq(conversation)
    expect(result.message).to eq(message)
    expect(result.contact).to eq(conversation.contact)
  end

  it 'resolves via additional_attributes whatsapp_jid' do
    conversation = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: lid })

    result = described_class.new(inbox: inbox, chat_ids: [jid, lid], source_id: 'missing').resolve

    expect(result.conversation).to eq(conversation)
    expect(result.message).to be_nil
    expect(result.contact).to eq(conversation.contact)
  end

  it 'resolves via contact_inboxes source_id and returns contact when no conversation exists yet' do
    contact = create(:contact, account: account)
    create(:contact_inbox, contact: contact, inbox: inbox, source_id: jid)

    result = described_class.new(inbox: inbox, chat_ids: [jid]).resolve

    expect(result.conversation).to be_nil
    expect(result.contact).to eq(contact)

    conversation = create(:conversation, account: account, inbox: inbox, contact: contact,
                                         contact_inbox: contact.contact_inboxes.find_by!(inbox_id: inbox.id))
    found = described_class.new(inbox: inbox, chat_ids: [jid]).resolve

    expect(found.conversation).to eq(conversation)
  end

  it 'resolves via contact identifier' do
    contact = create(:contact, account: account, identifier: lid)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: 'other-source')
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)

    result = described_class.new(inbox: inbox, chat_ids: [lid]).resolve

    expect(result.conversation).to eq(conversation)
    expect(result.contact).to eq(contact)
  end

  it 'resolves via Brazilian phone variants and fails closed when multiple contacts match' do
    contact = create(:contact, account: account, phone_number: '+5511999999999')
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: 'legacy-src')
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)

    result = described_class.new(inbox: inbox, chat_ids: ['551199999999@s.whatsapp.net']).resolve
    expect(result.conversation).to eq(conversation)
    expect(result.contact).to eq(contact)

    duplicate = create(:contact, account: account, phone_number: '+551199999999')
    create(:contact_inbox, contact: duplicate, inbox: inbox, source_id: 'legacy-src-2')

    ambiguous = described_class.new(inbox: inbox, chat_ids: ['551199999999@s.whatsapp.net']).resolve
    expect(ambiguous).not_to be_found
    expect(ambiguous.conversation).to be_nil
    expect(ambiguous.contact).to be_nil
  end

  it 'never matches group chats or ambiguous whatsapp_jid conversations' do
    group_conv = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: '120363001@g.us' })
    create(:message, account: account, inbox: inbox, conversation: group_conv, message_type: :incoming, source_id: 'grp-msg')

    expect(described_class.new(inbox: inbox, chat_ids: ['120363001@g.us'], source_id: 'grp-msg').resolve).not_to be_found
    expect(described_class.new(inbox: inbox, chat_ids: [jid], source_id: 'grp-msg').resolve).not_to be_found

    create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid })
    create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: lid })

    expect(described_class.new(inbox: inbox, chat_ids: [jid, lid]).resolve).not_to be_found
  end

  it 'resolves the latest conversation when the same contact has multiple conversations with matching JID aliases' do
    contact = create(:contact, account: account)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: jid)
    create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                          status: :resolved, additional_attributes: { whatsapp_jid: lid })
    latest = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                                   status: :open, additional_attributes: { whatsapp_jid: jid })

    result = described_class.new(inbox: inbox, chat_ids: [jid, lid]).resolve

    expect(result.conversation).to eq(latest)
    expect(result.contact).to eq(contact)
  end
end
