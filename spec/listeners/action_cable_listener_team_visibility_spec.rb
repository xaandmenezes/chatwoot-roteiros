require 'rails_helper'

RSpec.describe ActionCableListener do
  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento', allow_auto_assign: true) }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) { create(:inbox, account: account, default_team: atendimento_team, restrict_visibility_by_team: true) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:atendimento_agent) { create(:user, account: account, role: :agent) }
  let(:atendimento_peer) { create(:user, account: account, role: :agent) }
  let(:pos_venda_agent) { create(:user, account: account, role: :agent) }
  let(:listener) { described_class.instance }

  before do
    [admin, atendimento_agent, atendimento_peer, pos_venda_agent].each { |agent| create(:inbox_member, inbox: inbox, user: agent) }
    create(:team_member, team: atendimento_team, user: atendimento_agent)
    create(:team_member, team: atendimento_team, user: atendimento_peer)
    create(:team_member, team: pos_venda_team, user: pos_venda_agent)
  end

  it 'broadcasts soft access_revoked to previous assignee and teammates on pos_venda handoff' do
    conversation = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: atendimento_agent)
    conversation.update!(team: pos_venda_team)

    event = Events::Base.new(
      Events::Types::TEAM_CHANGED,
      Time.zone.now,
      conversation: conversation,
      changed_attributes: { 'team_id' => [atendimento_team.id, pos_venda_team.id], 'assignee_id' => [atendimento_agent.id, nil] }
    )

    expect(ActionCableBroadcastJob).to receive(:perform_later).with(
      contain_exactly(atendimento_agent.pubsub_token, atendimento_peer.pubsub_token),
      'conversation.access_revoked',
      hash_including(conversation_id: conversation.display_id, soft: true, account_id: account.id)
    )
    expect(ActionCableBroadcastJob).to receive(:perform_later).with(
      array_including(admin.pubsub_token, atendimento_agent.pubsub_token, atendimento_peer.pubsub_token, pos_venda_agent.pubsub_token),
      Events::Types::TEAM_CHANGED,
      anything,
      hash_including(restricted_conversation_id: conversation.id)
    )

    listener.team_changed(event)
  end

  it 'keeps an explicitly shared co-responsible out of access_revoked' do
    conversation = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: atendimento_agent)
    conversation.update!(team: pos_venda_team)
    Conversations::SharedAccess.grant!(conversation, atendimento_agent.id)

    event = Events::Base.new(
      Events::Types::TEAM_CHANGED,
      Time.zone.now,
      conversation: conversation,
      changed_attributes: { 'team_id' => [atendimento_team.id, pos_venda_team.id], 'assignee_id' => [atendimento_agent.id, nil] }
    )

    expect(ActionCableBroadcastJob).to receive(:perform_later).with(
      [atendimento_peer.pubsub_token],
      'conversation.access_revoked',
      hash_including(conversation_id: conversation.display_id, soft: true, account_id: account.id)
    )
    expect(ActionCableBroadcastJob).to receive(:perform_later).with(
      array_including(admin.pubsub_token, atendimento_agent.pubsub_token, atendimento_peer.pubsub_token, pos_venda_agent.pubsub_token),
      Events::Types::TEAM_CHANGED,
      anything,
      hash_including(restricted_conversation_id: conversation.id)
    )

    listener.team_changed(event)
  end

  it 'filters ActionCableBroadcastJob recipients to authorized team members and admins only' do
    conversation = create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: nil)
    all_tokens = [admin.pubsub_token, atendimento_agent.pubsub_token, pos_venda_agent.pubsub_token]

    delivered_tokens = []
    allow(ActionCable.server).to receive(:broadcast) { |token, _payload| delivered_tokens << token }

    ActionCableBroadcastJob.perform_now(
      all_tokens,
      Events::Types::TEAM_CHANGED,
      conversation.push_event_data.merge(account_id: account.id),
      restricted_conversation_id: conversation.id
    )

    expect(delivered_tokens).to contain_exactly(admin.pubsub_token, pos_venda_agent.pubsub_token)
  end
end
