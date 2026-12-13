require 'rails_helper'

RSpec.describe 'Conversation Travel Dates AI API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:contact) { create(:contact, account: account, custom_attributes: { 'hotel' => 'Resort Bahia' }) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }
  let(:extract_path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/travel_dates/extract" }
  let(:apply_path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/travel_dates/apply" }
  let(:pending_path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/travel_dates/pending" }
  let(:extractor) { instance_double(Psr::TravelDates::ExtractorService) }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    allow(Psr::TravelDates::ExtractorService).to receive(:new).with(conversation: conversation).and_return(extractor)
  end

  describe 'authorization' do
    it 'forbids API access token requests and unauthorized agents' do
      outsider = create(:user, account: account, role: :agent)

      post extract_path, headers: { 'api_access_token' => agent.access_token.token }
      expect(response).to have_http_status(:forbidden)

      post extract_path, headers: outsider.create_new_auth_token
      expect(response).to have_http_status(:unauthorized).or have_http_status(:forbidden)
    end
  end

  describe 'POST /travel_dates/extract' do
    it 'auto-applies high-confidence dates when contact fields are empty and preserves other custom_attributes' do
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: '2026-12-24',
        fim_da_viagem: '2026-12-31',
        confidence: 'high',
        evidence: 'Cliente confirmou chegada 24/12 e retorno 31/12',
        interests: %w[Trancoso Casal]
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'status' => 'applied',
        'conflict' => false,
        'interests' => %w[Trancoso Casal]
      )
      expect(contact.reload.custom_attributes).to eq(
        'hotel' => 'Resort Bahia',
        'data_de_chegada' => '2026-12-24T12:00:00.000Z',
        'fim_da_viagem' => '2026-12-31T12:00:00.000Z'
      )
    end

    it 'returns suggestion with conflict when contact already has different dates' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-20T03:00:00.000Z' })
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: '2026-12-24',
        fim_da_viagem: '2026-12-31',
        confidence: 'high',
        evidence: 'Remarcou para 24/12 a 31/12',
        interests: ['Arraial']
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'status' => 'suggestion',
        'conflict' => true,
        'extracted' => { 'data_de_chegada' => '2026-12-24', 'fim_da_viagem' => '2026-12-31' },
        'existing' => { 'data_de_chegada' => '2026-12-20', 'fim_da_viagem' => nil },
        'evidence' => 'Remarcou para 24/12 a 31/12',
        'interests' => ['Arraial']
      )
      expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2026-12-20T03:00:00.000Z')
    end

    it 'returns suggestion without auto-applying when confidence is medium' do
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: '2026-12-24',
        fim_da_viagem: nil,
        confidence: 'medium',
        evidence: 'Mencionou sexta que vem',
        interests: ['Recife de Fora']
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('status' => 'suggestion', 'conflict' => false, 'confidence' => 'medium')
      expect(contact.reload.custom_attributes['data_de_chegada']).to be_nil
    end

    it 'returns not_found with detected interests when no exact dates are extracted' do
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: nil,
        fim_da_viagem: nil,
        confidence: 'low',
        evidence: 'Mencionou apenas janeiro',
        interests: %w[Trancoso Família]
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('status' => 'not_found', 'interests' => %w[Trancoso Família])
    end

    it 'returns 422 not_configured when no AI provider is configured for travel_dates' do
      allow(extractor).to receive(:call).and_raise(Psr::Ai::Client::NotConfiguredError, 'Not configured')

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'not_configured')
    end

    it 'returns 502 request_failed when AI provider request fails' do
      allow(extractor).to receive(:call).and_raise(Psr::Ai::Client::RequestError, 'Timeout')

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body).to include('error' => 'request_failed')
    end

    it 'returns 422 group_not_supported for WhatsApp group conversations' do
      group_contact = create(:contact, account: account, identifier: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, assignee: agent)
      group_extract_path = "/api/v1/accounts/#{account.id}/conversations/#{group_conv.display_id}/travel_dates/extract"

      expect(Psr::TravelDates::ExtractorService).not_to receive(:new)

      post group_extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'group_not_supported')
    end

    it 'returns conflict suggestion with incoherent_with_existing when partial high-confidence date inverts saved date' do
      contact.update!(custom_attributes: { 'hotel' => 'Resort Bahia', 'data_de_chegada' => '2026-12-24T12:00:00.000Z' })
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: nil,
        fim_da_viagem: '2026-12-20',
        confidence: 'high',
        evidence: 'Cliente volta dia 20/12',
        interests: ['Arraial']
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'status' => 'suggestion',
        'conflict' => true,
        'incoherent_with_existing' => true,
        'extracted' => { 'data_de_chegada' => nil, 'fim_da_viagem' => '2026-12-20' },
        'existing' => { 'data_de_chegada' => '2026-12-24', 'fim_da_viagem' => nil }
      )
      expect(contact.reload.custom_attributes['fim_da_viagem']).to be_nil
    end

    it 'marks medium-confidence partial suggestions as incoherent_with_existing when they invert saved dates' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T12:00:00.000Z' })
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: nil,
        fim_da_viagem: '2026-12-20',
        confidence: 'medium',
        evidence: 'Mencionou volta dia 20/12',
        interests: []
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'status' => 'suggestion',
        'conflict' => true,
        'incoherent_with_existing' => true,
        'confidence' => 'medium'
      )
    end

    it 'clears any persisted pending suggestion when extract auto-applies dates' do
      conversation.update!(additional_attributes: { Psr::TravelDates::PendingSuggestionStore::ATTR_KEY => { 'status' => 'suggestion' } })
      allow(extractor).to receive(:call).and_return(
        data_de_chegada: '2026-12-24',
        fim_da_viagem: '2026-12-31',
        confidence: 'high',
        evidence: 'Chegada 24/12',
        interests: []
      )

      post extract_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('applied')
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end
  end

  describe 'POST /travel_dates/apply' do
    it 'force-applies normalized noon UTC dates on explicit agent confirmation' do
      contact.update!(custom_attributes: { 'hotel' => 'Resort Bahia', 'data_de_chegada' => '2026-12-20T03:00:00.000Z' })

      post apply_path,
           headers: agent.create_new_auth_token,
           params: {
             data_de_chegada: '2026-12-24',
             fim_da_viagem: '2026-12-31',
             evidence: 'Confirmado pelo agente',
             interests: ['Trancoso']
           },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('applied')
      expect(response.parsed_body['custom_attributes']).to include(
        'hotel' => 'Resort Bahia',
        'data_de_chegada' => '2026-12-24T12:00:00.000Z',
        'fim_da_viagem' => '2026-12-31T12:00:00.000Z'
      )
    end

    it 'returns 422 when submitted dates are incoherent or empty' do
      post apply_path,
           headers: agent.create_new_auth_token,
           params: { data_de_chegada: '2026-12-31', fim_da_viagem: '2026-12-24' },
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'invalid_dates')
    end

    it 'clears conflicting saved opposite date when clear_conflicting is true' do
      contact.update!(custom_attributes: { 'hotel' => 'Resort Bahia', 'data_de_chegada' => '2026-12-24T12:00:00.000Z' })

      post apply_path,
           headers: agent.create_new_auth_token,
           params: { fim_da_viagem: '2026-12-20', clear_conflicting: true },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('applied')
      expect(contact.reload.custom_attributes).to eq(
        'hotel' => 'Resort Bahia',
        'fim_da_viagem' => '2026-12-20T12:00:00.000Z'
      )
    end

    it 'returns 422 when partial date inverts existing date without clear_conflicting' do
      contact.update!(custom_attributes: { 'data_de_chegada' => '2026-12-24T12:00:00.000Z' })

      post apply_path,
           headers: agent.create_new_auth_token,
           params: { fim_da_viagem: '2026-12-20' },
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'invalid_dates')
    end

    it 'returns 422 group_not_supported on apply for WhatsApp group conversations' do
      group_contact = create(:contact, account: account, identifier: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, assignee: agent)
      group_apply_path = "/api/v1/accounts/#{account.id}/conversations/#{group_conv.display_id}/travel_dates/apply"

      post group_apply_path,
           headers: agent.create_new_auth_token,
           params: { data_de_chegada: '2026-12-24' },
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'group_not_supported')
    end

    it 'clears any persisted pending suggestion when apply succeeds' do
      conversation.update!(additional_attributes: { Psr::TravelDates::PendingSuggestionStore::ATTR_KEY => { 'status' => 'suggestion' } })

      post apply_path,
           headers: agent.create_new_auth_token,
           params: { data_de_chegada: '2026-12-24', fim_da_viagem: '2026-12-31' },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(Psr::TravelDates::PendingSuggestionStore.fetch(conversation.reload)).to be_nil
    end
  end

  describe 'DELETE /travel_dates/pending' do
    it 'clears the persisted pending suggestion and returns dismissed status' do
      conversation.update!(
        additional_attributes: {
          'note' => 'keep',
          Psr::TravelDates::PendingSuggestionStore::ATTR_KEY => { 'status' => 'suggestion' }
        }
      )

      delete pending_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq('status' => 'dismissed')
      expect(conversation.reload.additional_attributes).to eq('note' => 'keep')
    end

    it 'returns dismissed idempotently when no pending suggestion exists' do
      delete pending_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq('status' => 'dismissed')
    end

    it 'forbids API access tokens and rejects WhatsApp groups' do
      delete pending_path, headers: { 'api_access_token' => agent.access_token.token }
      expect(response).to have_http_status(:forbidden)

      group_contact = create(:contact, account: account, identifier: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, assignee: agent)
      group_pending_path = "/api/v1/accounts/#{account.id}/conversations/#{group_conv.display_id}/travel_dates/pending"

      delete group_pending_path, headers: agent.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'group_not_supported')
    end
  end
end
