require 'rails_helper'

RSpec.describe Psr::SalesTask do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, name: 'Maria Silva') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
  end

  describe 'validations and callbacks' do
    it 'syncs contact_id from conversation and enforces account boundaries' do
      task = described_class.create!(
        account: account,
        user: agent,
        conversation: conversation,
        title: '  Retornar proposta  ',
        due_at: 2.hours.from_now
      )

      expect(task.title).to eq('Retornar proposta')
      expect(task.contact_id).to eq(contact.id)

      missing_target = described_class.new(account: account, user: agent, title: 'Sem vinculo', due_at: 1.hour.from_now)
      expect(missing_target).not_to be_valid

      foreign_contact = create(:contact, account: other_account)
      cross_account = described_class.new(account: account, user: agent, contact: foreign_contact, title: 'Cross', due_at: 1.hour.from_now)
      expect(cross_account).not_to be_valid

      foreign_user = create(:user, account: other_account)
      cross_user = described_class.new(account: account, user: foreign_user, contact: contact, title: 'Cross user', due_at: 1.hour.from_now)
      expect(cross_user).not_to be_valid
    end

    it 'manages completed_at on status transitions and clears notified_at when rescheduled to the future' do
      task = described_class.create!(
        account: account,
        user: agent,
        conversation: conversation,
        title: 'Ligar para cliente',
        due_at: 1.hour.ago,
        notified_at: 30.minutes.ago
      )

      task.update!(due_at: 3.hours.from_now)
      expect(task.reload.notified_at).to be_nil

      task.completed!
      expect(task.reload.completed_at).to be_present

      task.pending!
      expect(task.reload.completed_at).to be_nil
    end
  end

  describe '#bucket and #push_event_data' do
    it 'classifies overdue, today, upcoming, and completed buckets using account timezone' do
      account.update!(reporting_timezone: 'America/Sao_Paulo')
      now = Time.find_zone('America/Sao_Paulo').local(2026, 12, 11, 14, 0, 0)

      overdue_task = described_class.create!(account: account, user: agent, contact: contact, title: 'Atrasada', due_at: now - 10.minutes)
      today_task = described_class.create!(account: account, user: agent, contact: contact, title: 'Hoje', due_at: now + 2.hours)
      upcoming_task = described_class.create!(account: account, user: agent, contact: contact, title: 'Amanha', due_at: now + 1.day)
      completed_task = described_class.create!(
        account: account, user: agent, contact: contact, title: 'Feita', due_at: now - 1.day, status: :completed
      )

      expect(overdue_task.bucket(now: now)).to eq('overdue')
      expect(today_task.bucket(now: now)).to eq('today')
      expect(upcoming_task.bucket(now: now)).to eq('upcoming')
      expect(completed_task.bucket(now: now)).to eq('completed')

      expect(overdue_task.push_event_data).to include(
        id: overdue_task.id,
        title: 'Atrasada',
        status: 'pending',
        contact_id: contact.id,
        contact_name: 'Maria Silva',
        conversation_id: nil
      )
    end
  end

  describe '.visible_to' do
    it 'enforces individual ownership and restricted inbox visibility' do
      own_task = described_class.create!(account: account, user: agent, conversation: conversation, title: 'Minha', due_at: 1.hour.from_now)
      contact_only = described_class.create!(account: account, user: agent, contact: contact, title: 'Contato', due_at: 2.hours.from_now)
      other_conv = create(:conversation, account: account, inbox: inbox, assignee: other_agent)
      reassigned_task = described_class.create!(
        account: account, user: agent, conversation: other_conv, title: 'Reatribuida', due_at: 1.hour.from_now
      )
      other_user_task = described_class.create!(account: account, user: other_agent, conversation: other_conv, title: 'Dele', due_at: 1.hour.from_now)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        visible_ids = described_class.visible_to(agent, account).pluck(:id)
        expect(visible_ids).to contain_exactly(own_task.id, contact_only.id)
        expect(visible_ids).not_to include(reassigned_task.id, other_user_task.id)

        inbox.inbox_members.find_by!(user: agent).update!(supervisor: true)
        expect(described_class.visible_to(agent, account).pluck(:id)).to contain_exactly(own_task.id, contact_only.id, reassigned_task.id)

        admin_task = described_class.create!(account: account, user: admin, conversation: other_conv, title: 'Admin', due_at: 1.hour.from_now)
        expect(described_class.visible_to(admin, account).pluck(:id)).to eq([admin_task.id])
      end
    end
  end
end
