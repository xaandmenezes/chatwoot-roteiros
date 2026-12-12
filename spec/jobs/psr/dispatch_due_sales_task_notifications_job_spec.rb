require 'rails_helper'

RSpec.describe Psr::DispatchDueSalesTaskNotificationsJob do
  it 'is enqueued on the scheduled_jobs queue and delegates to SalesTaskNotificationDispatcher without modifying conversations' do
    expect(described_class.new.queue_name).to eq('scheduled_jobs')

    account = create(:account)
    inbox = create(:channel_api, account: account).inbox
    agent = create(:user, account: account, role: :agent)
    inbox.inbox_members.create!(user: agent)
    team = create(:team, account: account, name: 'atendimento/vendas')
    create(:team_member, team: team, user: agent)
    conversation = create(:conversation, account: account, inbox: inbox, assignee: agent, team: team, status: :open)
    conversation.update!(last_activity_at: 10.days.ago)

    task = Psr::SalesTask.create!(
      account: account,
      user: agent,
      conversation: conversation,
      title: 'Follow-up comercial',
      due_at: 2.minutes.ago
    )

    expect do
      described_class.perform_now
    end.to change(Notification, :count).by(1)

    expect(task.reload.notified_at).to be_present
    expect(conversation.reload.team_id).to eq(team.id)
    expect(conversation.assignee_id).to eq(agent.id)
    expect(conversation.status).to eq('open')
  end
end
