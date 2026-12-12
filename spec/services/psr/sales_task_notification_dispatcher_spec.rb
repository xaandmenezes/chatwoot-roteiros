require 'rails_helper'

RSpec.describe Psr::SalesTaskNotificationDispatcher do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:contact) { create(:contact, account: account, name: 'João Viari') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
  end

  describe '.dispatch_due!' do
    context 'with due, future, and completed tasks' do
      let!(:due_task) do
        Psr::SalesTask.create!(
          account: account,
          user: agent,
          created_by: agent,
          conversation: conversation,
          title: 'Enviar orçamento atualizado',
          due_at: 5.minutes.ago
        )
      end
      let!(:future_task) do
        Psr::SalesTask.create!(
          account: account,
          user: agent,
          conversation: conversation,
          title: 'Futuro',
          due_at: 2.hours.from_now
        )
      end
      let!(:completed_task) do
        Psr::SalesTask.create!(
          account: account,
          user: agent,
          conversation: conversation,
          title: 'Concluída',
          due_at: 10.minutes.ago,
          status: :completed
        )
      end

      it 'creates in-app sales_task_due notifications once for due pending tasks without email or duplicate cleanup' do
        expect do
          described_class.dispatch_due!
        end.to change(Notification, :count).by(1)
                                           .and(have_enqueued_job(Notification::EmailNotificationJob).exactly(0).times)
                                           .and(have_enqueued_job(Notification::RemoveDuplicateNotificationJob).exactly(0).times)

        expect(due_task.reload.notified_at).to be_present
        expect(future_task.reload.notified_at).to be_nil
        expect(completed_task.reload.notified_at).to be_nil
        expect { described_class.dispatch_due! }.not_to change(Notification, :count)
      end

      it 'formats sales_task_due notification payload and skips duplicate cleanup' do
        described_class.dispatch_due!
        notification = Notification.last

        expect(notification).to have_attributes(
          notification_type: 'sales_task_due',
          primary_actor: due_task,
          user: agent,
          push_message_title: 'Task reminder: Enviar orçamento atualizado',
          push_message_body: 'João Viari: Enviar orçamento atualizado'
        )
        expect(notification.fcm_push_data[:primary_actor]).to include(
          'id' => due_task.id,
          'title' => 'Enviar orçamento atualizado',
          'conversation_id' => conversation.display_id,
          'contact_id' => contact.id
        )
        expect { Notification::RemoveDuplicateNotificationJob.perform_now(notification) }.not_to change(Notification, :count)
      end
    end

    it 'respects PSR_RESTRICTED_INBOX_ID for both dispatch and Notification.visible_to / deliverable?' do
      hidden_conv = create(:conversation, account: account, inbox: inbox, contact: contact, assignee: other_agent)
      blocked_task = Psr::SalesTask.create!(
        account: account,
        user: agent,
        conversation: hidden_conv,
        title: 'Conversa reatribuída',
        due_at: 5.minutes.ago
      )
      visible_task = Psr::SalesTask.create!(
        account: account,
        user: agent,
        conversation: conversation,
        title: 'Conversa minha',
        due_at: 5.minutes.ago
      )

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect { described_class.dispatch_due! }.to change(Notification, :count).by(1)
        expect(blocked_task.reload.notified_at).to be_nil
        expect(visible_task.reload.notified_at).to be_present

        notif = Notification.find_by!(primary_actor: visible_task)
        expect(Notification.visible_to(agent, account)).to include(notif)
        expect(notif.deliverable?).to be(true)

        conversation.update!(assignee: other_agent)
        expect(Notification.visible_to(agent, account)).not_to include(notif)
        expect(notif.reload.deliverable?).to be(false)
      end
    end

    it 'computes safe push URLs for conversation-linked and contact-only sales tasks' do
      conv_task = Psr::SalesTask.create!(
        account: account,
        user: agent,
        conversation: conversation,
        title: 'Com conversa',
        due_at: 1.minute.ago
      )
      contact_task = Psr::SalesTask.create!(
        account: account,
        user: agent,
        contact: contact,
        title: 'Só contato',
        due_at: 1.minute.ago
      )

      described_class.dispatch_due!

      conv_notif = Notification.find_by!(primary_actor: conv_task)
      contact_notif = Notification.find_by!(primary_actor: contact_task)

      conv_service = Notification::PushNotificationService.new(notification: conv_notif)
      contact_service = Notification::PushNotificationService.new(notification: contact_notif)

      expect(conv_service.send(:push_url)).to include("/app/accounts/#{account.id}/conversations/#{conversation.display_id}")
      expect(contact_service.send(:push_url)).to end_with("/app/accounts/#{account.id}/tasks")
    end
  end
end
