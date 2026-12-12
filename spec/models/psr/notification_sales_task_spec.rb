# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Notification do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:restricted_inbox) { create(:channel_api, account: account).inbox }
  let(:open_inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:contact) { create(:contact, account: account, name: 'Ana Viajante') }
  let(:blank_name_contact) { create(:contact, account: account, name: '') }
  let(:conversation) { create(:conversation, account: account, inbox: restricted_inbox, contact: contact, assignee: agent) }
  let(:other_conversation) { create(:conversation, account: account, inbox: restricted_inbox, contact: contact, assignee: other_agent) }
  let(:open_conversation) { create(:conversation, account: account, inbox: open_inbox, contact: contact, assignee: other_agent) }

  before do
    restricted_inbox.inbox_members.create!(user: agent)
    restricted_inbox.inbox_members.create!(user: other_agent)
    open_inbox.inbox_members.create!(user: agent)
    open_inbox.inbox_members.create!(user: other_agent)
  end

  describe 'Notification.visible_to' do
    it 'scopes Psr::SalesTask notifications to owner and conversation permissions with and without PSR_RESTRICTED_INBOX_ID' do
      conv_task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: conversation,
        title: 'Enviar roteiro', due_at: 5.minutes.ago
      )
      reassigned_task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: other_conversation,
        title: 'Conversa reatribuída', due_at: 5.minutes.ago
      )
      contact_only_task = Psr::SalesTask.create!(
        account: account, user: agent, contact: contact,
        title: 'Contato avulso', due_at: 5.minutes.ago
      )
      other_user_task = Psr::SalesTask.create!(
        account: account, user: other_agent, conversation: other_conversation,
        title: 'Outro vendedor', due_at: 5.minutes.ago
      )

      conv_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: conv_task)
      reassigned_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: reassigned_task)
      contact_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: contact_only_task)
      other_user_notif = create(
        :notification, account: account, user: other_agent, notification_type: 'sales_task_due', primary_actor: other_user_task
      )

      # Without restricted inbox: all of agent's sales task notifications are visible, never other users'
      with_modified_env(PSR_RESTRICTED_INBOX_ID: nil) do
        visible = Notification.visible_to(agent, account)
        expect(visible).to include(conv_notif, reassigned_notif, contact_notif)
        expect(visible).not_to include(other_user_notif)
      end

      # With restricted inbox: reassigned restricted conversation task is hidden until supervisor=true
      with_modified_env(PSR_RESTRICTED_INBOX_ID: restricted_inbox.id.to_s) do
        visible = Notification.visible_to(agent, account)
        expect(visible).to include(conv_notif, contact_notif)
        expect(visible).not_to include(reassigned_notif, other_user_notif)

        restricted_inbox.inbox_members.find_by!(user: agent).update!(supervisor: true)
        expect(Notification.visible_to(agent, account)).to include(conv_notif, reassigned_notif, contact_notif)
        expect(Notification.visible_to(agent, account)).not_to include(other_user_notif)
      end
    end
  end

  describe 'Notification#deliverable?' do
    it 'handles contact-only tasks, unrestricted inboxes, and restricted inboxes accurately' do
      contact_task = Psr::SalesTask.create!(account: account, user: agent, contact: contact, title: 'Só contato', due_at: 5.minutes.ago)
      open_conv_task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: open_conversation, title: 'Inbox aberta', due_at: 5.minutes.ago
      )
      restricted_blocked_task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: other_conversation, title: 'Inbox restrita', due_at: 5.minutes.ago
      )

      contact_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: contact_task)
      open_conv_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: open_conv_task)
      restricted_notif = create(
        :notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: restricted_blocked_task
      )

      with_modified_env(PSR_RESTRICTED_INBOX_ID: restricted_inbox.id.to_s) do
        expect(contact_notif.deliverable?).to be(true)
        expect(open_conv_notif.deliverable?).to be(true)
        expect(restricted_notif.deliverable?).to be(false)

        restricted_inbox.inbox_members.find_by!(user: agent).update!(supervisor: true)
        expect(restricted_notif.reload.deliverable?).to be(true)
      end
    end
  end

  describe 'Notification#process_notification_delivery' do
    it 'enqueues push notification when subscribed, while skipping EmailNotificationJob and RemoveDuplicateNotificationJob' do
      setting = agent.notification_settings.find_or_create_by!(account_id: account.id)
      setting.update!(push_sales_task_due: true, email_sales_task_due: true)

      task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: conversation,
        title: 'Confirmar reserva', due_at: 1.minute.ago
      )

      expect do
        create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: task)
      end.to have_enqueued_job(Notification::PushNotificationJob).exactly(1).times
                                                                 .and(have_enqueued_job(Notification::EmailNotificationJob).exactly(0).times)
                                                                 .and(have_enqueued_job(Notification::RemoveDuplicateNotificationJob).exactly(0).times)
    end
  end

  describe 'Notification payload formatting and PushNotificationService#push_url' do
    it 'formats push payload and push_url for conversation-linked tasks' do
      conv_task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: conversation,
        title: 'Enviar contrato', due_at: 2.minutes.ago
      )
      conv_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: conv_task)

      expect(conv_notif.push_message_title).to eq('Task reminder: Enviar contrato')
      expect(conv_notif.push_message_body).to eq('Ana Viajante: Enviar contrato')
      expect(conv_notif.fcm_push_data[:primary_actor]).to eq(
        'id' => conv_task.id,
        'title' => 'Enviar contrato',
        'conversation_id' => conversation.display_id,
        'contact_id' => contact.id
      )
      conv_push_service = Notification::PushNotificationService.new(notification: conv_notif)
      expect(conv_push_service.send(:push_url)).to include("/app/accounts/#{account.id}/conversations/#{conversation.display_id}")
    end

    it 'formats push payload and push_url for contact-only tasks' do
      contact_only_task = Psr::SalesTask.create!(
        account: account, user: agent, contact: blank_name_contact,
        title: 'Ligar sem nome', due_at: 2.minutes.ago
      )
      contact_notif = create(:notification, account: account, user: agent, notification_type: 'sales_task_due', primary_actor: contact_only_task)

      expect(contact_notif.push_message_title).to eq('Task reminder: Ligar sem nome')
      expect(contact_notif.push_message_body).to eq('Ligar sem nome')
      expect(contact_notif.fcm_push_data[:primary_actor]).to eq(
        'id' => contact_only_task.id,
        'title' => 'Ligar sem nome',
        'conversation_id' => nil,
        'contact_id' => blank_name_contact.id
      )
      contact_push_service = Notification::PushNotificationService.new(notification: contact_notif)
      expect(contact_push_service.send(:push_url)).to end_with("/app/accounts/#{account.id}/tasks")
    end
  end
end
