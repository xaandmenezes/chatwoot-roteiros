require 'rails_helper'

RSpec.describe 'Conversation Label API', type: :request do
  let(:account) { create(:account) }

  describe 'GET /api/v1/accounts/{account.id}/conversations/<id>/labels' do
    let(:conversation) { create(:conversation, account: account) }

    before do
      conversation.update_labels('label1, label2')
    end

    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        get api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user with access to the conversation' do
      let(:agent) { create(:user, account: account, role: :agent) }

      before do
        create(:inbox_member, inbox: conversation.inbox, user: agent)
      end

      it 'returns all the labels for the conversation' do
        get api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id),
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:success)
        expect(response.body).to include('label1')
        expect(response.body).to include('label2')
      end
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/conversations/<id>/labels' do
    let(:conversation) { create(:conversation, account: account) }

    before do
      conversation.update_labels('label1, label2')
    end

    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        post api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id),
             params: { labels: %w[label3 label4] },
             as: :json

        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user with access to the conversation' do
      let(:agent) { create(:user, account: account, role: :agent) }

      before do
        conversation.update_labels('label1, label2')
        create(:inbox_member, inbox: conversation.inbox, user: agent)
      end

      it 'creates labels for the conversation' do
        post api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id),
             params: { labels: %w[label3 label4] },
             headers: agent.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:success)
        expect(response.body).to include('label3')
        expect(response.body).to include('label4')
      end

      it 'enqueues Psr::ApplyTagAttributionJob when enabled and an origin label is applied without prior attribution' do
        with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
          expect do
            post api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id),
                 params: { labels: %w[google-ads] },
                 headers: agent.create_new_auth_token,
                 as: :json
          end.to have_enqueued_job(Psr::ApplyTagAttributionJob).with(conversation.id)
        end
      end

      it 'does not enqueue Psr::ApplyTagAttributionJob when attribution already exists or feature is disabled' do
        with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
          expect do
            post api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id),
                 params: { labels: %w[google-ads] },
                 headers: agent.create_new_auth_token,
                 as: :json
          end.not_to have_enqueued_job(Psr::ApplyTagAttributionJob)
        end

        Psr::StructuredAttributionService.call(conversation: conversation, resolution_method: 'ref_code', attributes: { ref_code: 'REF1' })
        with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
          expect do
            post api_v1_account_conversation_labels_url(account_id: account.id, conversation_id: conversation.display_id),
                 params: { labels: %w[meta-ads] },
                 headers: agent.create_new_auth_token,
                 as: :json
          end.not_to have_enqueued_job(Psr::ApplyTagAttributionJob)
        end
      end
    end
  end
end
