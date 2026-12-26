require 'rails_helper'
require Rails.root.join('db/migrate/20261226132147_enforce_lock_to_single_conversation_for_compatible_inboxes')

RSpec.describe InboxSingleConversationLock do
  let(:account) { create(:account) }

  describe 'enforcing lock_to_single_conversation on compatible channels' do
    it 'forces lock_to_single_conversation to true on create and update for API inboxes' do
      channel = create(:channel_api, account: account)
      inbox = channel.inbox

      expect(inbox.lock_to_single_conversation).to be(true)

      inbox.update!(lock_to_single_conversation: false)
      expect(inbox.reload.lock_to_single_conversation).to be(true)
    end

    it 'forces lock_to_single_conversation to true for all compatible channel types' do
      InboxSingleConversationLock::COMPATIBLE_CHANNEL_TYPES.each do |channel_type|
        inbox = Inbox.new(account: account, name: 'Test Inbox', channel_type: channel_type, lock_to_single_conversation: false)
        inbox.valid?
        expect(inbox.lock_to_single_conversation).to be(true)
      end

      channels = [
        create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false),
        create(:channel_instagram, account: account),
        create(:channel_telegram, account: account),
        create(:channel_sms, account: account),
        create(:channel_tiktok, account: account)
      ]

      channels.each do |channel|
        inbox = channel.inbox
        expect(inbox.lock_to_single_conversation).to be(true)

        inbox.update!(lock_to_single_conversation: false)
        expect(inbox.reload.lock_to_single_conversation).to be(true)
      end
    end

    it 'enforces lock_to_single_conversation on Facebook, Line, and Twilio inboxes' do
      allow(Facebook::Messenger::Subscriptions).to receive(:subscribe).and_return(true)
      allow(Facebook::Messenger::Subscriptions).to receive(:unsubscribe).and_return(true)

      facebook_inbox = create(:inbox, account: account, channel: build(:channel_facebook_page, account: account, inbox: nil))
      line_inbox = create(:inbox, account: account, channel: build(:channel_line, account: account, inbox: nil))
      twilio_inbox = create(:channel_twilio_sms, account: account).inbox
      twilio_inbox.update!(lock_to_single_conversation: false)

      expect(facebook_inbox.reload.lock_to_single_conversation).to be(true)
      expect(line_inbox.reload.lock_to_single_conversation).to be(true)
      expect(twilio_inbox.reload.lock_to_single_conversation).to be(true)
    end

    it 'does not force lock_to_single_conversation on non-compatible channels like WebWidget or Email' do
      widget_inbox = create(:channel_widget, account: account).inbox
      email_inbox = create(:channel_email, account: account).inbox

      expect(widget_inbox.supports_single_conversation_lock?).to be(false)
      expect(widget_inbox.lock_to_single_conversation).to be(false)
      expect(email_inbox.supports_single_conversation_lock?).to be(false)
      expect(email_inbox.lock_to_single_conversation).to be(false)
    end
  end

  describe 'backfill migration' do
    it 'updates existing compatible inboxes with lock_to_single_conversation=false while leaving web widgets untouched' do
      api_inbox = create(:channel_api, account: account).inbox
      widget_inbox = create(:channel_widget, account: account).inbox

      api_inbox.update_column(:lock_to_single_conversation, false) # rubocop:disable Rails/SkipsModelValidations
      expect(api_inbox.reload.lock_to_single_conversation).to be(false)

      EnforceLockToSingleConversationForCompatibleInboxes.new.up

      expect(api_inbox.reload.lock_to_single_conversation).to be(true)
      expect(widget_inbox.reload.lock_to_single_conversation).to be(false)
    end
  end
end
