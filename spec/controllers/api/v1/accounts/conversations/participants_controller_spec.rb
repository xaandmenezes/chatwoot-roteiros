require 'rails_helper'

RSpec.describe 'Conversation Participants API', type: :request do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:foreign_participant) { create(:user, account: create(:account), role: :agent) }

  before do
    create(:inbox_member, inbox: conversation.inbox, user: agent)
  end

  describe 'GET /api/v1/accounts/{account.id}/conversations/<id>/paricipants' do
    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        get api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user with access to the conversation' do
      let(:participant1) { create(:user, account: account, role: :agent) }
      let(:participant2) { create(:user, account: account, role: :agent) }

      before do
        create(:inbox_member, inbox: conversation.inbox, user: participant1)
        create(:inbox_member, inbox: conversation.inbox, user: participant2)
      end

      it 'returns all the partipants for the conversation' do
        create(:conversation_participant, conversation: conversation, user: participant1)
        create(:conversation_participant, conversation: conversation, user: participant2)
        get api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:success)
        expect(response.body).to include(participant1.email)
        expect(response.body).to include(participant2.email)
      end
    end
  end

  describe 'POST /api/v1/accounts/{account.id}/conversations/<id>/participants' do
    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        post api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:participant) { create(:user, account: account, role: :agent) }

      before do
        create(:inbox_member, inbox: conversation.inbox, user: participant)
      end

      it 'creates a new participants when its authorized agent' do
        params = { user_ids: [participant.id] }

        expect(conversation.conversation_participants.count).to eq(0)
        post api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
             params: params,
             headers: agent.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:success)
        expect(response.body).to include(participant.email)
        expect(conversation.conversation_participants.count).to eq(1)
      end

      it 'rejects foreign participant ids without exposing user details' do
        params = { user_ids: [participant.id, foreign_participant.id] }

        post api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
             params: params,
             headers: agent.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body).to eq('error' => 'Invalid participant IDs')
        expect(response.body).not_to include(foreign_participant.email)
        expect(conversation.conversation_participants).to be_empty
      end

      it 'notifies unread counts when a participant is added' do
        account.enable_features!(:conversation_unread_counts, :unread_count_for_filters)
        allow(Rails.configuration.dispatcher).to receive(:dispatch)
        params = { user_ids: [participant.id] }

        post api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
             params: params,
             headers: agent.create_new_auth_token,
             as: :json

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          'conversation.unread_count_changed',
          kind_of(ActiveSupport::TimeWithZone),
          conversation: conversation
        )
      end

      it 'refreshes unread counts when participation changes in the separated WhatsApp inbox' do
        account.enable_features!(:conversation_unread_counts)
        inbox = conversation.inbox
        inbox.update!(channel: create(:channel_api, account: account))
        allow(Rails.configuration.dispatcher).to receive(:dispatch)

        with_modified_env(RYZE_GROUPS_INBOX_ENABLED: 'true', RYZE_INBOX_ID: inbox.id.to_s) do
          post api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
               params: { user_ids: [participant.id] },
               headers: agent.create_new_auth_token,
               as: :json
        end

        expect(response).to have_http_status(:success)
        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          'conversation.unread_count_changed',
          kind_of(ActiveSupport::TimeWithZone),
          conversation: conversation
        )
      end
    end
  end

  describe 'PUT /api/v1/accounts/{account.id}/conversations/<id>/participants' do
    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        put api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:participant) { create(:user, account: account, role: :agent) }
      let(:participant_to_be_added) { create(:user, account: account, role: :agent) }
      let(:participant_to_be_removed) { create(:user, account: account, role: :agent) }

      before do
        create(:inbox_member, inbox: conversation.inbox, user: participant)
        create(:inbox_member, inbox: conversation.inbox, user: participant_to_be_added)
        create(:inbox_member, inbox: conversation.inbox, user: participant_to_be_removed)
      end

      it 'updates participants when its authorized agent' do
        params = { user_ids: [participant.id, participant_to_be_added.id] }
        create(:conversation_participant, conversation: conversation, user: participant)
        create(:conversation_participant, conversation: conversation, user: participant_to_be_removed)

        expect(conversation.conversation_participants.count).to eq(2)
        put api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
            params: params,
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:success)
        expect(response.body).to include(participant.email)
        expect(response.body).to include(participant_to_be_added.email)
        expect(conversation.conversation_participants.count).to eq(2)
      end

      it 'rejects foreign participant ids without changing existing participants' do
        create(:conversation_participant, conversation: conversation, user: participant)
        params = { user_ids: [participant_to_be_added.id, foreign_participant.id] }

        patch api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
              params: params,
              headers: agent.create_new_auth_token,
              as: :json

        expect(response).to have_http_status(:unprocessable_entity)
        expect(response.parsed_body).to eq('error' => 'Invalid participant IDs')
        expect(response.body).not_to include(foreign_participant.email)
        expect(conversation.conversation_participants.reload.pluck(:user_id)).to eq([participant.id])
      end

      it 'notifies unread counts when participant membership changes' do
        account.enable_features!(:conversation_unread_counts, :unread_count_for_filters)
        allow(Rails.configuration.dispatcher).to receive(:dispatch)
        params = { user_ids: [participant.id, participant_to_be_added.id] }
        create(:conversation_participant, conversation: conversation, user: participant)
        create(:conversation_participant, conversation: conversation, user: participant_to_be_removed)

        put api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
            params: params,
            headers: agent.create_new_auth_token,
            as: :json

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          'conversation.unread_count_changed',
          kind_of(ActiveSupport::TimeWithZone),
          conversation: conversation
        )
      end
    end
  end

  describe 'DELETE /api/v1/accounts/{account.id}/conversations/<id>/participants' do
    context 'when it is an unauthenticated user' do
      it 'returns unauthorized' do
        delete api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id)
        expect(response).to have_http_status(:unauthorized)
      end
    end

    context 'when it is an authenticated user' do
      let(:participant) { create(:user, account: account, role: :agent) }

      before do
        create(:inbox_member, inbox: conversation.inbox, user: participant)
      end

      it 'deletes participants when its authorized agent' do
        params = { user_ids: [participant.id] }
        create(:conversation_participant, conversation: conversation, user: participant)

        expect(conversation.conversation_participants.count).to eq(1)
        delete api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
               params: params,
               headers: agent.create_new_auth_token,
               as: :json

        expect(response).to have_http_status(:success)
        expect(conversation.conversation_participants.count).to eq(0)
      end

      it 'notifies unread counts when a participant is removed' do
        account.enable_features!(:conversation_unread_counts, :unread_count_for_filters)
        allow(Rails.configuration.dispatcher).to receive(:dispatch)
        params = { user_ids: [participant.id] }
        create(:conversation_participant, conversation: conversation, user: participant)

        delete api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: conversation.display_id),
               params: params,
               headers: agent.create_new_auth_token,
               as: :json

        expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
          'conversation.unread_count_changed',
          kind_of(ActiveSupport::TimeWithZone),
          conversation: conversation
        )
      end
    end
  end

  describe 'restricted inbox shared co-responsibles' do
    let(:sales_team) { create(:team, account: account, name: 'vendas', allow_auto_assign: true) }
    let(:post_sale_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
    let(:restricted_inbox) { create(:inbox, account: account, default_team: sales_team, restrict_visibility_by_team: true) }
    let(:post_sale_agent) { create(:user, account: account, role: :agent) }
    let(:sales_agent) { create(:user, account: account, role: :agent) }
    let(:historical_agent) { create(:user, account: account, role: :agent) }
    let(:restricted_conversation) do
      create(:conversation, account: account, inbox: restricted_inbox, team: post_sale_team, assignee: post_sale_agent)
    end

    before do
      [post_sale_agent, sales_agent, historical_agent].each { |u| create(:inbox_member, inbox: restricted_inbox, user: u) }
      create(:team_member, team: post_sale_team, user: post_sale_agent)
      create(:team_member, team: sales_team, user: sales_agent)
      create(:team_member, team: sales_team, user: historical_agent)
    end

    it 'hides non-shared historical participants and grants shared_access on update' do
      create(:conversation_participant, conversation: restricted_conversation, user: historical_agent, shared_access: false)

      get api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: restricted_conversation.display_id),
          headers: post_sale_agent.create_new_auth_token,
          as: :json

      expect(response).to have_http_status(:success)
      expect(response.body).not_to include(historical_agent.email)

      patch api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: restricted_conversation.display_id),
            params: { user_ids: [post_sale_agent.id, sales_agent.id] },
            headers: post_sale_agent.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:success)
      expect(Conversations::SharedAccess.shared_with?(restricted_conversation, sales_agent)).to be(true)
      expect(Conversations::TeamVisibility.allowed?(restricted_conversation, sales_agent)).to be(true)
    end

    it 'revokes shared_access and broadcasts access_revoked when a co-responsible is removed' do
      Conversations::SharedAccess.grant!(restricted_conversation, sales_agent.id)

      expect(ActionCableBroadcastJob).to receive(:perform_later).with(
        [sales_agent.pubsub_token],
        'conversation.access_revoked',
        hash_including(conversation_id: restricted_conversation.display_id, soft: true, account_id: account.id)
      )
      allow(ActionCableBroadcastJob).to receive(:perform_later).with(anything, Events::Types::CONVERSATION_UPDATED, anything, anything)

      patch api_v1_account_conversation_participants_url(account_id: account.id, conversation_id: restricted_conversation.display_id),
            params: { user_ids: [post_sale_agent.id] },
            headers: post_sale_agent.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:success)
      expect(Conversations::SharedAccess.shared_with?(restricted_conversation, sales_agent)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(restricted_conversation, sales_agent)).to be(false)
    end
  end
end
