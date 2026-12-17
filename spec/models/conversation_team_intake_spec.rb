require 'rails_helper'

RSpec.describe Conversation do
  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento', allow_auto_assign: true) }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) do
    create(
      :inbox,
      account: account,
      enable_auto_assignment: true,
      default_team: atendimento_team,
      restrict_visibility_by_team: true
    )
  end

  let(:atendimento_agent) { create(:user, account: account, role: :agent) }
  let(:pos_venda_agent) { create(:user, account: account, role: :agent) }
  let(:dual_agent) { create(:user, account: account, role: :agent) }

  before do
    [atendimento_agent, pos_venda_agent, dual_agent].each do |agent|
      create(:inbox_member, inbox: inbox, user: agent)
    end
    create(:team_member, team: atendimento_team, user: atendimento_agent)
    create(:team_member, team: pos_venda_team, user: pos_venda_agent)
    create(:team_member, team: atendimento_team, user: dual_agent)
    create(:team_member, team: pos_venda_team, user: dual_agent)

    allow(OnlineStatusTracker).to receive(:get_available_users).with(account.id).and_return(
      atendimento_agent.id.to_s => 'online',
      pos_venda_agent.id.to_s => 'online'
    )
  end

  it 'assigns default_team synchronously on creation and never auto-assigns to pos_venda' do
    conversation = create(:conversation, account: account, inbox: inbox, team: nil, assignee: nil)

    expect(conversation.reload.team_id).to eq(atendimento_team.id)
    expect(conversation.assignee_id).to eq(atendimento_agent.id)
  end

  it 'assigns default_team when an incoming message arrives on a teamless legacy conversation' do
    conversation = create(:conversation, account: account, inbox: inbox, team: atendimento_team)
    conversation.update_columns(team_id: nil, assignee_id: nil) # rubocop:disable Rails/SkipsModelValidations

    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming)

    expect(conversation.reload.team_id).to eq(atendimento_team.id)
    expect(conversation.assignee_id).to eq(atendimento_agent.id)
  end

  it 'keeps a pos_venda conversation in pos_venda when the customer replies' do
    conversation = create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: nil)

    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming)

    expect(conversation.reload.team_id).to eq(pos_venda_team.id)
    expect(conversation.assignee_id).to be_nil
  end

  it 'clears assignee even for dual-team members when handing off to pos_venda' do
    conversation = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: dual_agent)

    conversation.update!(team: pos_venda_team)

    expect(conversation.reload.team_id).to eq(pos_venda_team.id)
    expect(conversation.assignee_id).to be_nil
  end

  it 'clears pos_venda assignee and auto-assigns to an online atendimento agent when returning to atendimento' do
    conversation = create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: pos_venda_agent)

    conversation.update!(team: atendimento_team)

    expect(conversation.reload.team_id).to eq(atendimento_team.id)
    expect(conversation.assignee_id).to eq(atendimento_agent.id)
  end

  it 'keeps team as pos_venda when assigning an atendimento agent directly without changing team' do
    conversation = create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: nil)

    conversation.update!(assignee: atendimento_agent)

    expect(conversation.reload.team_id).to eq(pos_venda_team.id)
    expect(conversation.assignee_id).to eq(atendimento_agent.id)
  end
end
