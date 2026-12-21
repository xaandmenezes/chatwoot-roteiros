require 'rails_helper'

RSpec.describe Psr::OutboundEmailPolicy do
  include ActiveJob::TestHelper

  describe '.user_emails_only?' do
    it 'defaults to true when PSR_USER_EMAILS_ONLY is not set' do
      with_modified_env(PSR_USER_EMAILS_ONLY: nil) do
        expect(described_class.user_emails_only?).to be(true)
        expect(described_class.allow_non_user_emails?).to be(false)
      end
    end

    it 'returns false when PSR_USER_EMAILS_ONLY is set to false' do
      with_modified_env(PSR_USER_EMAILS_ONLY: 'false') do
        expect(described_class.user_emails_only?).to be(false)
        expect(described_class.allow_non_user_emails?).to be(true)
      end
    end
  end

  describe '.allowed_mailer?' do
    it 'allows user account and authentication mailers by default' do
      expect(described_class.allowed_mailer?(Devise::Mailer)).to be(true)
      expect(described_class.allowed_mailer?(EmailDeliveryTestMailer)).to be(true)
      expect(described_class.allowed_mailer?(Enterprise::DeviceVerificationMailer)).to be(true) if defined?(Enterprise::DeviceVerificationMailer)
    end

    it 'blocks operational, conversation, team, and administrator mailers by default' do
      expect(described_class.allowed_mailer?(AgentNotifications::ConversationNotificationsMailer)).to be(false)
      expect(described_class.allowed_mailer?(ConversationReplyMailer)).to be(false)
      expect(described_class.allowed_mailer?(TeamNotifications::AutomationNotificationMailer)).to be(false)
      expect(described_class.allowed_mailer?(AdministratorNotifications::AccountNotificationMailer)).to be(false)
      expect(described_class.allowed_mailer?(AdministratorNotifications::ChannelNotificationsMailer)).to be(false)
      expect(described_class.allowed_mailer?(PortalInstructionsMailer)).to be(false)
    end
  end

  describe 'end-to-end delivery enforcement', type: :mailer do
    let(:account) { create(:account) }
    let(:agent) { create(:user, account: account, role: :agent, confirmed_at: Time.current) }
    let(:conversation) { create(:conversation, account: account) }

    around do |example|
      with_modified_env(SMTP_ADDRESS: 'smtp.resend.com', PSR_USER_EMAILS_ONLY: nil) { example.run }
    end

    before do
      ActiveJob::Base.queue_adapter = :test
      allow(Devise::Mailer).to receive(:delivery_method).and_return(:test)
      allow(EmailDeliveryTestMailer).to receive(:delivery_method).and_return(:test)
      allow(AgentNotifications::ConversationNotificationsMailer).to receive(:delivery_method).and_return(:test)
      allow(PortalInstructionsMailer).to receive(:delivery_method).and_return(:test)
      ActionMailer::Base.deliveries.clear
    end

    it 'delivers user authentication emails via Devise::Mailer' do
      expect do
        Devise::Mailer.reset_password_instructions(agent, 'reset-token').deliver_now
      end.to change { ActionMailer::Base.deliveries.count }.by(1)
    end

    it 'delivers Super Admin user test emails via EmailDeliveryTestMailer' do
      expect do
        EmailDeliveryTestMailer.delivery_test(agent.email, agent.name).deliver_now
      end.to change { ActionMailer::Base.deliveries.count }.by(1)
    end

    it 'blocks conversation assignment mailer delivery even when SMTP_ADDRESS is set' do
      expect do
        AgentNotifications::ConversationNotificationsMailer
          .with(account: account)
          .conversation_assignment(conversation, agent, nil)
          .deliver_now
      end.not_to(change { ActionMailer::Base.deliveries.count })
    end

    it 'blocks non-user mailers via after_action even if smtp_config_set_or_development? is bypassed' do
      mailer_instance = PortalInstructionsMailer.new
      portal = create(:portal, account: account, custom_domain: 'help.example.com')
      allow(PortalInstructionsMailer).to receive(:new).and_return(mailer_instance)
      allow(mailer_instance).to receive(:smtp_config_set_or_development?).and_return(true)

      with_modified_env(HELPCENTER_URL: 'https://help.example.com') do
        expect do
          PortalInstructionsMailer.send_cname_instructions(portal: portal, recipient_email: 'admin@example.com').deliver_now
        end.not_to(change { ActionMailer::Base.deliveries.count })
      end
    end

    it 'does not enqueue EmailNotificationJob even when legacy email_flags are persisted' do
      setting = agent.notification_settings.find_by!(account_id: account.id)
      setting.selected_email_flags = [:email_conversation_assignment]
      setting.save!

      expect do
        create(:notification, notification_type: :conversation_assignment, user: agent, account: account, primary_actor: conversation)
      end.not_to have_enqueued_job(Notification::EmailNotificationJob)
    end
  end
end
