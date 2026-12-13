require 'rails_helper'

RSpec.describe 'Conversation PSR Recap API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }
  let(:show_path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/psr_recap" }
  let(:refresh_path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/psr_recap/refresh" }
  let(:settings_double) do
    instance_double(
      Psr::Ai::Settings,
      feature_configured_fast?: true,
      auto_recap_enabled?: true,
      recap_daily_account_limit: 150
    )
  end

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    allow(Psr::Ai::Settings).to receive(:new).with(account).and_return(settings_double)
  end

  after do
    Psr::Recap::TriggerService.release_inflight!(conversation.id)
    Redis::Alfred.delete(Psr::Recap::TriggerService.daily_account_key(account.id))
  end

  describe 'authorization and group guard' do
    it 'forbids API access token requests and unauthorized agents' do
      outsider = create(:user, account: account, role: :agent)

      get show_path, headers: { 'api_access_token' => agent.access_token.token }
      expect(response).to have_http_status(:forbidden)

      post refresh_path, headers: outsider.create_new_auth_token
      expect(response).to have_http_status(:unauthorized).or have_http_status(:forbidden)
    end

    it 'returns 422 group_not_supported for WhatsApp group conversations on show and refresh' do
      group_contact = create(:contact, account: account, identifier: '120363000000000@g.us')
      group_conv = create(:conversation, account: account, inbox: inbox, contact: group_contact, assignee: agent)
      group_base = "/api/v1/accounts/#{account.id}/conversations/#{group_conv.display_id}/psr_recap"

      get group_base, headers: agent.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'group_not_supported')

      post "#{group_base}/refresh", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'group_not_supported')
    end
  end

  describe 'GET /psr_recap' do
    it 'returns recap payload with display_id and skip_reason without blocking HTTP on LLM when ineligible' do
      recap = Psr::ConversationRecap.create!(
        conversation: conversation,
        summary_text: 'Cliente busca passeio para Trancoso.',
        status: 'idle',
        last_message_id: 9821,
        generated_at: Time.zone.parse('2026-12-13T22:10:00Z')
      )
      allow(Psr::Recap::TriggerService).to receive(:enqueue_if_eligible!).with(conversation).and_return(
        enqueued: false,
        recap: recap,
        eligibility: { eligible: false, reason: :below_depth }
      )

      get show_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq(
        'conversation_id' => conversation.display_id,
        'summary_text' => 'Cliente busca passeio para Trancoso.',
        'status' => 'idle',
        'generated_at' => '2026-12-13T22:10:00Z',
        'last_message_id' => 9821,
        'configured' => true,
        'auto_enabled' => true,
        'eligible' => false,
        'skip_reason' => 'below_depth'
      )
    end

    it 'enqueues lazy background generation and returns updating status when eligible' do
      eligibility_double = instance_double(Psr::Recap::EligibilityService, evaluate: { eligible: true, mode: :full, reason: nil })
      allow(Psr::Recap::EligibilityService).to receive(:new).with(conversation).and_return(eligibility_double)

      expect do
        get show_path, headers: agent.create_new_auth_token
      end.to have_enqueued_job(Psr::ConversationRecapJob).with(conversation.id, force: false).on_queue('low').exactly(:once)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'conversation_id' => conversation.display_id,
        'status' => 'updating',
        'eligible' => true,
        'skip_reason' => nil
      )
    end
  end

  describe 'POST /psr_recap/refresh' do
    it 'returns 422 not_configured when recap feature has no configured provider' do
      allow(settings_double).to receive(:feature_configured_fast?).with('recap').and_return(false)

      post refresh_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body).to eq('error' => 'not_configured')
    end

    it 'enqueues forced manual refresh and returns 202 Accepted with updating payload' do
      expect do
        post refresh_path, headers: agent.create_new_auth_token
      end.to have_enqueued_job(Psr::ConversationRecapJob).with(conversation.id, force: true).on_queue('low').exactly(:once)

      expect(response).to have_http_status(:accepted)
      expect(response.parsed_body).to include(
        'conversation_id' => conversation.display_id,
        'status' => 'updating',
        'configured' => true,
        'auto_enabled' => true
      )
    end
  end
end
