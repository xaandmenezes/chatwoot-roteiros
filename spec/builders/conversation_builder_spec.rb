require 'rails_helper'

describe ConversationBuilder do
  let(:account) { create(:account) }
  let!(:sms_channel) { create(:channel_sms, account: account) }
  let!(:api_channel) { create(:channel_api, account: account) }
  let!(:sms_inbox) { create(:inbox, channel: sms_channel, account: account) }
  let!(:api_inbox) { create(:inbox, channel: api_channel, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:contact_sms_inbox) { create(:contact_inbox, contact: contact, inbox: sms_inbox) }
  let(:contact_api_inbox) { create(:contact_inbox, contact: contact, inbox: api_inbox) }

  describe '#perform' do
    it 'creates sms conversation' do
      conversation = described_class.new(
        contact_inbox: contact_sms_inbox,
        params: {}
      ).perform

      expect(conversation.contact_inbox_id).to eq(contact_sms_inbox.id)
    end

    it 'creates api conversation' do
      conversation = described_class.new(
        contact_inbox: contact_api_inbox,
        params: {}
      ).perform

      expect(conversation.contact_inbox_id).to eq(contact_api_inbox.id)
    end

    it 'preserves caller metadata and leaves internal conversation state to the server' do
      params = ActionController::Parameters.new(
        additional_attributes: { browser: { name: 'Fixture' }, mail_subject: 'Fixture subject', auto_reply: true,
                                 captain_waiting_resolved_at: Time.current.iso8601 },
        custom_attributes: { reference: 'fixture' }
      )

      conversation = described_class.new(contact_inbox: contact_api_inbox, params: params).perform.reload

      expect(conversation.additional_attributes).to eq('browser' => { 'name' => 'Fixture' }, 'mail_subject' => 'Fixture subject')
      expect(conversation.custom_attributes).to eq('reference' => 'fixture')
    end

    it 'leaves Telegram routing fields to the channel' do
      channel = create(:channel_telegram, account: account)
      contact_inbox = create(:contact_inbox, contact: contact, inbox: channel.inbox)
      params = ActionController::Parameters.new(additional_attributes: { chat_id: 'fixture', business_connection_id: 'fixture' })

      conversation = described_class.new(contact_inbox: contact_inbox, params: params).perform.reload

      expect(conversation.additional_attributes).to be_empty
    end

    it 'leaves TikTok routing and capabilities to the channel' do
      channel = create(:channel_tiktok, account: account)
      contact_inbox = create(:contact_inbox, contact: contact, inbox: channel.inbox)
      params = ActionController::Parameters.new(additional_attributes: { conversation_id: 'fixture', tiktok_capabilities: { image_send: true } })

      conversation = described_class.new(contact_inbox: contact_inbox, params: params).perform.reload

      expect(conversation.additional_attributes).to be_empty
    end

    it 'leaves WhatsApp call permission tracking to the channel' do
      channel = create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false)
      contact_inbox = create(:contact_inbox, contact: contact, inbox: channel.inbox)
      params = ActionController::Parameters.new(
        additional_attributes: { call_permission_requests: { 'fixture' => {} }, call_permission_requested_at: Time.current.iso8601,
                                 call_permission_request_message_id: 'fixture' }
      )

      conversation = described_class.new(contact_inbox: contact_inbox, params: params).perform.reload

      expect(conversation.additional_attributes).to be_empty
    end

    context 'when lock_to_single_conversation is true for sms inbox' do
      before do
        sms_inbox.update!(lock_to_single_conversation: true)
      end

      it 'creates sms conversation when existing conversation is not present' do
        conversation = described_class.new(
          contact_inbox: contact_sms_inbox,
          params: {}
        ).perform

        expect(conversation.contact_inbox_id).to eq(contact_sms_inbox.id)
      end

      it 'returns last from existing sms conversations when existing conversation is not present' do
        create(:conversation, contact_inbox: contact_sms_inbox)
        existing_conversation = create(:conversation, contact_inbox: contact_sms_inbox)
        conversation = described_class.new(
          contact_inbox: contact_sms_inbox,
          params: {}
        ).perform

        expect(conversation.id).to eq(existing_conversation.id)
      end
    end

    context 'when lock_to_single_conversation is true for api inbox' do
      it 'enforces lock_to_single_conversation by default and reuses a resolved conversation with its assignee' do
        assignee = create(:user, account: account, role: :agent)
        existing_conversation = create(
          :conversation,
          account: account,
          inbox: api_inbox,
          contact: contact,
          contact_inbox: contact_api_inbox,
          assignee: assignee,
          status: :resolved
        )

        conversation = described_class.new(
          contact_inbox: contact_api_inbox,
          params: {}
        ).perform

        expect(api_inbox.reload.lock_to_single_conversation).to be(true)
        expect(conversation.id).to eq(existing_conversation.id)
        expect(conversation.assignee_id).to eq(assignee.id)
      end

      it 'creates conversation when existing api conversation is not present' do
        conversation = described_class.new(
          contact_inbox: contact_api_inbox,
          params: {}
        ).perform

        expect(conversation.contact_inbox_id).to eq(contact_api_inbox.id)
      end

      it 'returns last from existing api conversations when existing conversation is not present' do
        create(:conversation, contact_inbox: contact_api_inbox)
        existing_conversation = create(:conversation, contact_inbox: contact_api_inbox)
        conversation = described_class.new(
          contact_inbox: contact_api_inbox,
          params: {}
        ).perform

        expect(conversation.id).to eq(existing_conversation.id)
      end
    end

    context 'when creating a conversation in the configured Ryze direct inbox' do
      let(:bridge_user) { create(:user, account: account) }
      let(:agent_user) { create(:user, account: account) }
      let(:direct_jid) { '5511999999999@s.whatsapp.net' }

      around do |example|
        with_modified_env(
          RYZE_DIRECT_INBOX_ENABLED: 'true',
          RYZE_INBOX_ID: api_inbox.id.to_s,
          RYZE_NATIVE_BRIDGE_USER_ID: bridge_user.id.to_s,
          RYZE_INSTANCE_NAME: 'psr-test',
          RYZE_HISTORY_BINDING_SECRET: 'test-only-binding-secret'
        ) { example.run }
      end

      it 'preserves valid direct whatsapp_jid for API token bridge requests while stripping all ryze_* keys' do
        params = ActionController::Parameters.new(
          additional_attributes: {
            whatsapp_jid: direct_jid,
            ryze_history_binding: 'forged-signature',
            ryze_outbound_delivery: { state: 'confirmed' },
            referral: 'meta'
          }
        )

        conversation = described_class.new(
          contact_inbox: contact_api_inbox, params: params, user: bridge_user, api_token_request: true
        ).perform.reload

        expect(conversation.additional_attributes).to eq('whatsapp_jid' => direct_jid, 'referral' => 'meta')
        expect(Ryze::HistoryBinding.verified?(conversation)).to be(false)
      end

      it 'preserves valid @lid and @g.us whatsapp_jid values for API token bridge requests via Current.user' do
        ['100200300400500@lid', '120363012345678901@g.us', '5511999999999-1592046600@g.us'].each do |jid|
          Current.user = bridge_user
          other_contact = create(:contact, account: account)
          other_ci = create(:contact_inbox, contact: other_contact, inbox: api_inbox)
          params = ActionController::Parameters.new(additional_attributes: { whatsapp_jid: jid })
          conversation = described_class.new(contact_inbox: other_ci, params: params, api_token_request: true).perform.reload
          expect(conversation.additional_attributes).to eq('whatsapp_jid' => jid)
        end
      ensure
        Current.reset
      end

      it 'strips whatsapp_jid for non-API bridge sessions, regular agents, and unauthenticated callers' do
        params = ActionController::Parameters.new(
          additional_attributes: { whatsapp_jid: direct_jid, ryze_history_binding: 'forged', referral: 'allowed' }
        )

        session_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)
        agent_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)
        anon_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)

        session_conv = described_class.new(contact_inbox: session_ci, params: params, user: bridge_user).perform.reload
        agent_conv = described_class.new(contact_inbox: agent_ci, params: params, user: agent_user, api_token_request: true).perform.reload
        anon_conv = described_class.new(contact_inbox: anon_ci, params: params, api_token_request: true).perform.reload

        expect(session_conv.additional_attributes).to eq('referral' => 'allowed')
        expect(agent_conv.additional_attributes).to eq('referral' => 'allowed')
        expect(anon_conv.additional_attributes).to eq('referral' => 'allowed')
      end

      it 'strips invalid whatsapp_jid values even for API token bridge requests' do
        ['invalid-jid', '12345@s.whatsapp.net', 'not-digits@g.us', '5511999999999@evil.net', ''].each do |bad_jid|
          bad_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)
          params = ActionController::Parameters.new(additional_attributes: { whatsapp_jid: bad_jid, referral: 'ok' })
          conversation = described_class.new(
            contact_inbox: bad_ci, params: params, user: bridge_user, api_token_request: true
          ).perform.reload
          expect(conversation.additional_attributes).to eq('referral' => 'ok')
        end
      end

      it 'strips whatsapp_jid on duplicate JID, BR phone variant, same-contact split-brain, or concurrent unique violation' do
        create(:conversation, account: account, inbox: api_inbox, additional_attributes: { 'whatsapp_jid' => '551199999999@s.whatsapp.net' })
        variant_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)
        variant_params = ActionController::Parameters.new(additional_attributes: { whatsapp_jid: direct_jid, referral: 'variant' })
        variant_conv = described_class.new(
          contact_inbox: variant_ci, params: variant_params, user: bridge_user, api_token_request: true
        ).perform.reload
        expect(variant_conv.additional_attributes).to eq('referral' => 'variant')

        create(:conversation, account: account, inbox: api_inbox, contact: contact, contact_inbox: contact_api_inbox,
                              additional_attributes: { 'whatsapp_jid' => '100200300400500@lid' })
        split_ci = create(:contact_inbox, contact: contact, inbox: api_inbox)
        split_params = ActionController::Parameters.new(additional_attributes: { whatsapp_jid: '5511888887777@s.whatsapp.net', referral: 'split' })
        split_conv = described_class.new(
          contact_inbox: split_ci, params: split_params, user: bridge_user, api_token_request: true
        ).perform.reload
        expect(split_conv.additional_attributes).to eq('referral' => 'split')

        race_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)
        race_params = ActionController::Parameters.new(additional_attributes: { whatsapp_jid: '5511777776666@s.whatsapp.net', referral: 'race' })
        raised = false
        allow(Conversation).to receive(:create!).and_wrap_original do |original, *args|
          unless raised
            raised = true
            raise ActiveRecord::RecordNotUnique, "duplicate key value violates unique constraint \"#{Ryze::WhatsappJid::UNIQUE_INDEX_NAME}\""
          end

          original.call(*args)
        end

        race_conv = described_class.new(contact_inbox: race_ci, params: race_params, user: bridge_user, api_token_request: true).perform.reload
        expect(race_conv.additional_attributes).to eq('referral' => 'race')
      end

      it 'applies a trusted server-side whatsapp_jid after stripping caller metadata' do
        other_contact = create(:contact, account: account)
        other_ci = create(:contact_inbox, contact: other_contact, inbox: api_inbox)
        params = ActionController::Parameters.new(
          additional_attributes: {
            whatsapp_jid: '5511888887777@s.whatsapp.net',
            ryze_outbound_delivery: { state: 'confirmed' },
            referral: 'kept'
          }
        )

        conversation = described_class.new(
          contact_inbox: other_ci, params: params, trusted_whatsapp_jid: direct_jid
        ).perform.reload

        expect(conversation.additional_attributes).to eq('whatsapp_jid' => direct_jid, 'referral' => 'kept')
      end

      it 'accepts a trusted group JID and rejects invalid or conflicting trusted JIDs' do
        group_contact = create(:contact, account: account)
        group_ci = create(:contact_inbox, contact: group_contact, inbox: api_inbox)
        group_conv = described_class.new(
          contact_inbox: group_ci, params: {}, trusted_whatsapp_jid: '120363012345678901@g.us'
        ).perform.reload
        expect(group_conv.additional_attributes).to eq('whatsapp_jid' => '120363012345678901@g.us')

        create(:conversation, account: account, inbox: api_inbox, additional_attributes: { 'whatsapp_jid' => direct_jid })
        other_ci = create(:contact_inbox, contact: create(:contact, account: account), inbox: api_inbox)
        expect do
          described_class.new(contact_inbox: other_ci, params: {}, trusted_whatsapp_jid: 'invalid-jid').perform
        end.to raise_error(ActiveRecord::RecordInvalid).and not_change(Conversation, :count)
        expect do
          described_class.new(contact_inbox: other_ci, params: {}, trusted_whatsapp_jid: direct_jid).perform
        end.to raise_error(ActiveRecord::RecordInvalid).and not_change(Conversation, :count)
      end
    end
  end
end
