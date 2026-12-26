require 'rails_helper'

RSpec.describe 'WhatsApp groups summary' do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create(:inbox, account: account, channel: create(:channel_api, account: account)) }
  let(:url) { "/api/v1/accounts/#{account.id}/conversations/whatsapp_groups_summary" }
  let(:headers) { agent.create_new_auth_token }

  before do
    create(:inbox_member, user: agent, inbox: inbox)
  end

  around do |example|
    with_modified_env(RYZE_GROUPS_INBOX_ENABLED: 'true', RYZE_INBOX_ID: inbox.id.to_s) { example.run }
  end

  def create_group(jid:, name:, options: {})
    status = options.fetch(:status, :open)
    last_activity_at = options.fetch(:last_activity_at, Time.current)
    unread = options.fetch(:unread, false)
    contact = create(:contact, account: account, name: name, identifier: jid)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: jid)
    conversation = build_group_conversation(contact, contact_inbox, jid, status, unread)
    add_group_message(conversation, options, last_activity_at)
    conversation.update_columns(status: Conversation.statuses[status], last_activity_at: last_activity_at) # rubocop:disable Rails/SkipsModelValidations
    conversation
  end

  def build_group_conversation(contact, contact_inbox, jid, status, unread)
    create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      status: status,
      agent_last_seen_at: unread ? 2.hours.ago : 1.minute.from_now,
      additional_attributes: { 'whatsapp_jid' => jid }
    )
  end

  def add_group_message(conversation, options, last_activity_at)
    create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      message_type: options.fetch(:message_type, :incoming),
      content: options.fetch(:message_content, 'Olá grupo'),
      created_at: last_activity_at
    )
  end

  it 'prioritizes the latest unread open group and ignores direct and resolved conversations' do
    create_unread_conversation(account: account, inbox: inbox)
    create_group(
      jid: '120363000000000001@g.us',
      name: 'Grupo Lido Mais Recente',
      options: { last_activity_at: 1.minute.ago, unread: false, message_content: 'Tudo certo por aqui', message_type: :outgoing }
    )
    older_unread = create_group(
      jid: '120363000000000002@g.us',
      name: 'Financeiro Reservas',
      options: { last_activity_at: 15.minutes.ago, unread: true, message_content: 'PIX caiu' }
    )
    latest_unread = create_group(
      jid: '120363000000000003@g.us',
      name: 'Operação Passeios VIP',
      options: { last_activity_at: 5.minutes.ago, unread: true, message_content: 'Transfer das 14h adiantou' }
    )
    create_group(
      jid: '120363000000000004@g.us',
      name: 'Grupo Resolvido',
      options: { status: :resolved, last_activity_at: Time.current, unread: true, message_content: 'Já finalizado' }
    )

    expect(older_unread).to be_present

    get url, headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body['payload']
    expect(payload['unread_groups_count']).to eq(2)
    expect(payload['latest_group']).to include(
      'id' => latest_unread.display_id,
      'inbox_id' => inbox.id,
      'name' => 'Operação Passeios VIP',
      'unread_count' => 1
    )
    expect(payload['latest_group']['last_message']).to include('content' => 'Transfer das 14h adiantou')
  end

  it 'falls back to the most recent open group when all groups are read' do
    create_group(
      jid: '120363000000000011@g.us',
      name: 'Transfer & Motoristas',
      options: { last_activity_at: 30.minutes.ago, unread: false, message_content: 'Cheguei no hotel' }
    )
    latest_read = create_group(
      jid: '120363000000000012@g.us',
      name: 'Operação Passeios VIP',
      options: { last_activity_at: 2.minutes.ago, unread: false, message_content: 'Confirmado pela equipe!', message_type: :outgoing }
    )

    get url, headers: headers, as: :json

    expect(response).to have_http_status(:ok)
    payload = response.parsed_body['payload']
    expect(payload['unread_groups_count']).to eq(0)
    expect(payload['latest_group']).to include(
      'id' => latest_read.display_id,
      'name' => 'Operação Passeios VIP',
      'unread_count' => 0
    )
    expect(payload['latest_group']['last_message']).to include('content' => 'Confirmado pela equipe!')
  end

  it 'returns empty summary when groups inbox is disabled or agent has no access' do
    create_group(
      jid: '120363000000000021@g.us',
      name: 'Operação Passeios VIP',
      options: { unread: true }
    )

    with_modified_env(RYZE_GROUPS_INBOX_ENABLED: 'false') do
      get url, headers: headers, as: :json
      expect(response.parsed_body['payload']).to eq('unread_groups_count' => 0, 'latest_group' => nil)
    end

    inbox.inbox_members.find_by!(user: agent).destroy!
    get url, headers: headers, as: :json
    expect(response.parsed_body['payload']).to eq('unread_groups_count' => 0, 'latest_group' => nil)
  end
end
