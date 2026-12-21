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
      RYZE_GROUPS_INBOX_ENABLED: 'true',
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

  it 'heals missing whatsapp_jid preferring @s.whatsapp.net without callbacks, broadcasts, or updated_at churn' do
    conversation = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      additional_attributes: { 'umbler_historical_import' => true }
    )
    original_updated_at = conversation.reload.updated_at
    allow(Rails.configuration.dispatcher).to receive(:dispatch)
    event = build_event(chat: { jid: jid, lid: lid, type: 'private' })

    expect(described_class.new(inbox: inbox, event: event).perform).to be(true)
    expect(conversation.reload.additional_attributes).to eq('umbler_historical_import' => true, 'whatsapp_jid' => jid)
    expect(conversation.updated_at).to eq(original_updated_at)
    expect(Ryze::HistoryBinding.verified?(conversation)).to be(false)
    expect(Rails.configuration.dispatcher).not_to have_received(:dispatch)
  end

  it 'binds @lid when no @s.whatsapp.net identifier is present and resolves outgoing messages by source_id' do
    lid_contact = create(:contact, account: account, identifier: lid)
    lid_contact_inbox = create(:contact_inbox, contact: lid_contact, inbox: inbox, source_id: lid)
    conversation = create(:conversation, account: account, inbox: inbox, contact: lid_contact, contact_inbox: lid_contact_inbox)
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, source_id: 'WA-OUT-1')
    event = build_event(chat: { jid: '', lid: lid, type: 'private' }, source_id: 'WA-OUT-1', direction: 'outgoing')

    expect(described_class.new(inbox: inbox, event: event).perform).to be(true)
    expect(conversation.reload.additional_attributes).to eq('whatsapp_jid' => lid)
  end

  it 'prefers an active open conversation over a higher-ID dormant resolved Umbler import' do
    open_conv = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox, status: :open)
    dormant_umbler = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      status: :resolved,
      additional_attributes: { 'umbler_chat_id' => 'umbler-999' }
    )
    event = build_event(chat: { jid: jid, type: 'private' }, source_id: 'WA-NEW-1')

    expect(described_class.new(inbox: inbox, event: event).perform).to be(true)
    expect(open_conv.reload.additional_attributes['whatsapp_jid']).to eq(jid)
    expect(dormant_umbler.reload.additional_attributes['whatsapp_jid']).to be_nil
  end

  it 'skips when RYZE_DIRECT_INBOX_ENABLED is disabled' do
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    event = build_event(chat: { jid: jid, type: 'private' })

    with_modified_env(RYZE_DIRECT_INBOX_ENABLED: 'false') do
      expect(described_class.new(inbox: inbox, event: event).perform).to be(false)
    end
    expect(conversation.reload.additional_attributes['whatsapp_jid']).to be_nil
  end

  it 'prevents duplicate JIDs, BR phone variants, same-contact @lid split-brain, and unique-index races' do
    create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                          additional_attributes: { 'whatsapp_jid' => '200300400500600@lid' })
    second = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    create(:message, account: account, inbox: inbox, conversation: second, message_type: :incoming, source_id: 'WA-SPLIT-1')
    split_event = build_event(chat: { jid: jid, type: 'private' }, source_id: 'WA-SPLIT-1')

    expect(described_class.new(inbox: inbox, event: split_event).perform).to be(false)
    expect(second.reload.additional_attributes['whatsapp_jid']).to be_nil

    other_contact = create(:contact, account: account, phone_number: '+5511888881111')
    other_ci = create(:contact_inbox, contact: other_contact, inbox: inbox, source_id: '5511888881111')
    race_conv = create(:conversation, account: account, inbox: inbox, contact: other_contact, contact_inbox: other_ci)
    race_event = build_event(chat: { jid: '5511888881111@s.whatsapp.net', type: 'private' }, source_id: 'WA-RACE-1')
    allow(Ryze::WhatsappJid).to receive(:persist_without_callbacks).and_wrap_original do |original, conv, target_jid|
      conv.define_singleton_method(:update_columns) do |*_args|
        raise ActiveRecord::RecordNotUnique, "duplicate key value violates unique constraint \"#{Ryze::WhatsappJid::UNIQUE_INDEX_NAME}\""
      end
      original.call(conv, target_jid)
    end

    expect(described_class.new(inbox: inbox, event: race_event).perform).to be(false)
    expect(race_conv.reload.additional_attributes['whatsapp_jid']).to be_nil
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

  it 'ignores group events, non-RYZE_INBOX_ID inboxes, non-API inboxes, ambiguous contacts, and invalid JIDs' do
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
    group_event = build_event(chat: { jid: '120363012345678901@g.us', type: 'group' })
    direct_event = build_event(chat: { jid: jid, type: 'private' })
    invalid_event = build_event(chat: { jid: '123@s.whatsapp.net', type: 'private' })

    other_inbox = create(:channel_api, account: account).reload.inbox
    sms_inbox = create(:inbox, account: account)

    expect(described_class.new(inbox: inbox, event: group_event).perform).to be(false)
    expect(described_class.new(inbox: other_inbox, event: direct_event).perform).to be(false)
    expect(described_class.new(inbox: sms_inbox, event: direct_event).perform).to be(false)
    expect(described_class.new(inbox: inbox, event: invalid_event).perform).to be(false)

    duplicate_contact = create(:contact, account: account, phone_number: '+551199999999')
    create(:contact_inbox, contact: duplicate_contact, inbox: inbox, source_id: '551199999999')
    expect(described_class.new(inbox: inbox, event: direct_event).perform).to be(false)
    expect(conversation.reload.additional_attributes['whatsapp_jid']).to be_nil
  end
end
