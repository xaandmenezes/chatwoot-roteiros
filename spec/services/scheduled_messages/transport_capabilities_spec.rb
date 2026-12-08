require 'rails_helper'

RSpec.describe ScheduledMessages::TransportCapabilities do
  let(:account) { create(:account) }

  describe '.for_conversation and .for_inbox' do
    it 'disables approved_templates for Channel::Api and identifies ryze_api transport' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)

      capabilities = described_class.for_conversation(conversation)

      expect(capabilities).to eq(
        free_message: true,
        recurrence: true,
        approved_templates: false,
        transport: 'ryze_api',
        approved_templates_count: 0
      )
    end

    it 'enables approved_templates for Channel::Whatsapp only when approved templates exist' do
      channel_whatsapp = create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false)
      conversation = create(:conversation, account: account, inbox: channel_whatsapp.inbox)

      capabilities = described_class.for_conversation(conversation)

      expect(capabilities[:free_message]).to be(true)
      expect(capabilities[:recurrence]).to be(true)
      expect(capabilities[:approved_templates]).to be(true)
      expect(capabilities[:transport]).to eq('whatsapp_cloud')
      expect(capabilities[:approved_templates_count]).to eq(channel_whatsapp.message_templates.size)
    end

    it 'disables approved_templates for Channel::Whatsapp when no templates are approved' do
      channel_whatsapp = create(
        :channel_whatsapp,
        account: account,
        sync_templates: false,
        validate_provider_config: false,
        message_templates: [{ 'name' => 'pending_tpl', 'status' => 'PENDING', 'language' => 'en' }]
      )

      capabilities = described_class.for_inbox(channel_whatsapp.inbox)

      expect(capabilities[:approved_templates]).to be(false)
      expect(capabilities[:approved_templates_count]).to eq(0)
      expect(capabilities[:transport]).to eq('whatsapp_cloud')
    end

    it 'identifies non-api non-whatsapp channels by demodulized channel type' do
      inbox = create(:inbox, :with_email, account: account)

      capabilities = described_class.for_inbox(inbox)

      expect(capabilities[:free_message]).to be(true)
      expect(capabilities[:approved_templates]).to be(false)
      expect(capabilities[:transport]).to eq('email')
    end
  end
end
