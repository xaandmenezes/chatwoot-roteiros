require 'rails_helper'

RSpec.describe 'Internal Chat Polls API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:non_member) { create(:user, account: account) }
  let!(:private_channel) do
    InternalChat::ChannelCreateService.new(
      account: account,
      user: admin,
      params: { name: 'Enquetes', channel_type: 'private_channel', member_ids: [agent.id] }
    ).perform
  end
  let(:messages_path) { "/api/v1/accounts/#{account.id}/internal_chat/channels/#{private_channel.id}/messages" }

  def create_poll_for_channel
    post messages_path,
         params: {
           content: 'Escolha o horario',
           poll: {
             question: 'Qual horario da reuniao?',
             multiple_choice: false,
             allow_revote: true,
             options: ['09:00', '14:00', '17:00']
           }
         },
         headers: admin.create_new_auth_token,
         as: :json
    response.parsed_body['poll']
  end

  it 'creates a poll, allows voting, and allows withdrawing votes' do
    poll_data = create_poll_for_channel
    expect(response).to have_http_status(:created)
    poll_id = poll_data['id']
    first_option_id = poll_data['options'].first['id']

    post "/api/v1/accounts/#{account.id}/internal_chat/polls/#{poll_id}/vote",
         params: { option_ids: [first_option_id] },
         headers: agent.create_new_auth_token,
         as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['total_votes']).to eq(1)
    expect(response.parsed_body['user_voted_option_ids']).to eq([first_option_id])

    delete "/api/v1/accounts/#{account.id}/internal_chat/polls/#{poll_id}/vote",
           headers: agent.create_new_auth_token,
           as: :json

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body['total_votes']).to eq(0)
    expect(response.parsed_body['user_voted_option_ids']).to eq([])
  end

  it 'blocks non-members from voting on a private channel poll' do
    poll_data = create_poll_for_channel
    poll_id = poll_data['id']
    first_option_id = poll_data['options'].first['id']

    post "/api/v1/accounts/#{account.id}/internal_chat/polls/#{poll_id}/vote",
         params: { option_ids: [first_option_id] },
         headers: non_member.create_new_auth_token,
         as: :json

    expect(response).to have_http_status(:forbidden)
  end
end
