require 'rails_helper'

RSpec.describe 'Internal Chat Search API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:outsider) { create(:user, account: other_account) }
  let(:search_path) { "/api/v1/accounts/#{account.id}/internal_chat/search" }

  let!(:public_channel) do
    InternalChat::ChannelCreateService.new(
      account: account,
      user: admin,
      params: { name: 'Geral', channel_type: 'public_channel' }
    ).perform
  end
  let!(:private_channel) do
    InternalChat::ChannelCreateService.new(
      account: account,
      user: admin,
      params: { name: 'Secreto', channel_type: 'private_channel' }
    ).perform
  end
  let!(:other_account_channel) do
    InternalChat::ChannelCreateService.new(
      account: other_account,
      user: outsider,
      params: { name: 'Outra Conta', channel_type: 'public_channel' }
    ).perform
  end

  it 'returns messages older than 90 days while excluding unauthorized private channels and other accounts' do
    old_public_message = public_channel.messages.create!(
      account: account,
      sender: admin,
      content: 'Relatorio historico roteiro-antigo',
      created_at: 120.days.ago
    )
    private_message = private_channel.messages.create!(
      account: account,
      sender: admin,
      content: 'Segredo confidencial roteiro-antigo',
      created_at: 120.days.ago
    )
    other_account_channel.messages.create!(
      account: other_account,
      sender: outsider,
      content: 'Outro tenant roteiro-antigo',
      created_at: 120.days.ago
    )

    get search_path, params: { q: 'roteiro-antigo' }, headers: agent.create_new_auth_token
    expect(response).to have_http_status(:ok)
    agent_message_ids = response.parsed_body['payload']['messages'].pluck('id')
    expect(agent_message_ids).to eq([old_public_message.id])

    get search_path, params: { q: 'roteiro-antigo' }, headers: admin.create_new_auth_token
    expect(response).to have_http_status(:ok)
    admin_message_ids = response.parsed_body['payload']['messages'].pluck('id')
    expect(admin_message_ids).to contain_exactly(old_public_message.id, private_message.id)
  end
end
