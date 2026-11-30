require 'rails_helper'

RSpec.describe 'Conversation PSR Attribution API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:unauthorized_agent) { create(:user, account: account, role: :agent) }

  describe 'GET /api/v1/accounts/{account.id}/conversations/<id>/psr_attribution' do
    context 'when unauthenticated' do
      it 'returns unauthorized' do
        get api_v1_account_conversation_psr_attribution_url(account_id: account.id, conversation_id: conversation.display_id),
            as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when authenticated without inbox access' do
      it 'returns unauthorized/forbidden' do
        get api_v1_account_conversation_psr_attribution_url(account_id: account.id, conversation_id: conversation.display_id),
            headers: unauthorized_agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when requesting a conversation from another account' do
      let(:other_account) { create(:account) }
      let(:other_conversation) { create(:conversation, account: other_account) }

      before { create(:inbox_member, inbox: inbox, user: agent) }

      it 'returns not_found' do
        get api_v1_account_conversation_psr_attribution_url(account_id: account.id, conversation_id: other_conversation.display_id),
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:not_found)
      end
    end

    context 'when authorized agent requests attribution' do
      let(:first_touch_at) { Time.zone.parse('2026-11-26 14:00:00 UTC') }
      let(:clicked_at) { Time.zone.parse('2026-11-30 10:00:00 UTC') }
      let(:message_at) { Time.zone.parse('2026-11-30 10:00:42 UTC') }
      let(:structured_attrs) do
        {
          origin_channel: 'tracked_link', route_name: 'Caraíva', route_slug: 'caraiva', ref_code: 'CAR26',
          utm_source: 'instagram', utm_medium: 'cpc', utm_campaign: 'lal_views_reels', utm_content: 'lal_car',
          passeio: 'Caraíva', travel_month: '2026-12', landing_path: '/caraiva', referrer: 'https://instagram.com',
          sticky_hit: true, clicked_at: clicked_at, message_at: message_at,
          first_touch_source: 'google', first_touch_medium: 'cpc', first_touch_campaign: 'captacao_rj',
          first_touch_referrer: 'https://google.com', first_touch_landing_path: '/passeios',
          first_touch_at: first_touch_at
        }
      end

      before { create(:inbox_member, inbox: inbox, user: agent) }

      it 'returns null attribution and empty journey when unattributed' do
        get api_v1_account_conversation_psr_attribution_url(account_id: account.id, conversation_id: conversation.display_id),
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body['attribution']).to be_nil
        expect(body['journey']).to eq([])
        expect(body['touches']).to eq([])
      end

      it 'returns structured attribution, chronological journey, and [psr:*] touch notes' do
        Psr::StructuredAttributionService.call(conversation: conversation, resolution_method: 'ref_code', attributes: structured_attrs)
        contact.notes.create!(content: 'Anotação interna normal')
        touch_note = contact.notes.create!(
          content: 'Origem do contato: instagram / cpc · Caraíva · 30/11 10:00 [psr:abc12345]',
          created_at: message_at + 5.seconds
        )

        get api_v1_account_conversation_psr_attribution_url(account_id: account.id, conversation_id: conversation.display_id),
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body['attribution']).to include(
          'resolution_method' => 'ref_code', 'confidence' => 99, 'origin_label' => 'Meta Ads',
          'route_name' => 'Caraíva', 'ref_code' => 'CAR26', 'campaign_label' => 'Lookalike Views Reels',
          'content_label' => '[LAL] Caraíva Normal x Balsa', 'passeio' => 'Caraíva',
          'travel_month' => '2026-12', 'sticky_hit' => true, 'click_to_message_seconds' => 42
        )
        expect(body['attribution']['first_touch']).to include(
          'source' => 'google', 'campaign_label' => 'Captação RJ', 'at' => first_touch_at.iso8601
        )
        expect(body['touches']).to eq(
          [{ 'id' => touch_note.id, 'content' => touch_note.content, 'created_at' => touch_note.created_at.iso8601 }]
        )
        expect(body['journey'].pluck('kind')).to eq(%w[first_touch click whatsapp_entry touch])
      end
    end
  end
end
