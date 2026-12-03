require 'rails_helper'

RSpec.describe RecurringScheduledMessagePolicy, type: :policy do
  subject { described_class }

  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:other_account_user) { create(:user, account: other_account, role: :administrator) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:recurring_message) { create(:recurring_scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent) }

  let(:admin_context) { { user: administrator, account: account, account_user: administrator.account_users.find_by(account: account) } }
  let(:agent_context) { { user: agent, account: account, account_user: agent.account_users.find_by(account: account) } }
  let(:other_agent_context) { { user: other_agent, account: account, account_user: other_agent.account_users.find_by(account: account) } }
  let(:cross_account_context) do
    { user: other_account_user, account: other_account, account_user: other_account_user.account_users.find_by(account: other_account) }
  end

  permissions :index?, :show?, :create?, :update?, :destroy?, :cancel? do
    it 'permits administrators on account records' do
      expect(subject).to permit(admin_context, recurring_message)
    end

    it 'permits agents with inbox access' do
      create(:inbox_member, inbox: inbox, user: agent)
      expect(subject).to permit(agent_context, recurring_message)
    end

    it 'denies agents without inbox or team access' do
      expect(subject).not_to permit(other_agent_context, recurring_message)
    end

    it 'denies cross-account access' do
      expect(subject).not_to permit(cross_account_context, recurring_message)
    end

    it 'enforces PSR restricted inbox carteira access' do
      create(:inbox_member, inbox: inbox, user: agent)
      create(:inbox_member, inbox: inbox, user: other_agent)
      supervisor = create(:user, account: account, role: :agent)
      create(:inbox_member, inbox: inbox, user: supervisor, supervisor: true)
      supervisor_context = { user: supervisor, account: account, account_user: supervisor.account_users.find_by(account: account) }

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect(subject).to permit(admin_context, recurring_message)
        expect(subject).to permit(agent_context, recurring_message)
        expect(subject).to permit(supervisor_context, recurring_message)
        expect(subject).not_to permit(other_agent_context, recurring_message)
      end
    end
  end

  describe 'Scope' do
    before do
      recurring_message
      create(:inbox_member, inbox: inbox, user: agent)
    end

    it 'returns all account records for administrators and only accessible conversation records for agents' do
      other_inbox = create(:inbox, account: account)
      other_conversation = create(:conversation, account: account, inbox: other_inbox)
      other_recurring = create(:recurring_scheduled_message, account: account, inbox: other_inbox, conversation: other_conversation)

      expect(described_class::Scope.new(admin_context, RecurringScheduledMessage).resolve).to contain_exactly(recurring_message, other_recurring)
      expect(described_class::Scope.new(agent_context, RecurringScheduledMessage).resolve).to contain_exactly(recurring_message)
      expect(described_class::Scope.new(cross_account_context, RecurringScheduledMessage).resolve).to be_empty
    end
  end
end
