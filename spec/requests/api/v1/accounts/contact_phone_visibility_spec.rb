require 'rails_helper'

RSpec.describe 'Contact phone visibility by team', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:pj_agent) { create(:user, account: account, role: :agent) }
  let(:post_sale_agent) { create(:user, account: account, role: :agent) }
  let(:pj_team) { create(:team, account: account, name: 'atendimento pj', hide_contact_phone: true) }
  let(:post_sale_team) { create(:team, account: account, name: 'pos venda', hide_contact_phone: false) }
  let(:inbox) { create(:inbox, account: account) }
  let!(:contact) do
    create(
      :contact,
      account: account,
      name: '+5571999991234',
      email: 'cliente@example.com',
      phone_number: '+5571999991234',
      identifier: '5571999991234@s.whatsapp.net'
    )
  end
  let!(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5571999991234') }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox) }

  before do
    create(:team_member, team: pj_team, user: pj_agent)
    create(:team_member, team: post_sale_team, user: post_sale_agent)
    create(:inbox_member, inbox: inbox, user: pj_agent)
    create(:inbox_member, inbox: inbox, user: post_sale_agent)
  end

  describe 'Contacts API' do
    it 'hides phone, identifier, source_id, and phone-like name for PJ team' do
      get "/api/v1/accounts/#{account.id}/contacts/#{contact.id}", headers: pj_agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      body = response.parsed_body.fetch('payload')
      expect(body['phone_number']).to be_nil
      expect(body['phone_hidden']).to be(true)
      expect(body['identifier']).to be_nil
      expect(body['name']).to eq("Contato ##{contact.id}")
      expect(body['contact_inboxes'].first['source_id']).to be_nil
    end

    it 'keeps phone and identifier visible for post-sale team' do
      get "/api/v1/accounts/#{account.id}/contacts/#{contact.id}", headers: post_sale_agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      pv_body = response.parsed_body.fetch('payload')
      expect(pv_body['phone_number']).to eq('+5571999991234')
      expect(pv_body['identifier']).to eq('5571999991234@s.whatsapp.net')
    end

    it 'prevents phone search oracle and preserves phone_number on update for PJ team' do
      get "/api/v1/accounts/#{account.id}/contacts/search",
          params: { q: '999991234' },
          headers: pj_agent.create_new_auth_token,
          as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to be_empty

      put "/api/v1/accounts/#{account.id}/contacts/#{contact.id}",
          params: { name: 'Ana Souza', phone_number: '' },
          headers: pj_agent.create_new_auth_token,
          as: :json
      expect(response).to have_http_status(:ok)
      expect(contact.reload.name).to eq('Ana Souza')
      expect(contact.phone_number).to eq('+5571999991234')
    end

    it 'rejects phone_number contact filters for PJ team' do
      post "/api/v1/accounts/#{account.id}/contacts/filter",
           params: {
             payload: [{ attribute_key: 'phone_number', filter_operator: 'contains', values: ['99999'], query_operator: nil }]
           },
           headers: pj_agent.create_new_auth_token,
           as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'Copilot context builder' do
    it 'omits customer phone number from Copilot prompt for PJ team' do
      context = Psr::Copilot::ContextBuilder.new(conversation: conversation, user: pj_agent).build
      expect(context[:text]).not_to include('999991234')
      expect(context[:text]).to include('restrito por política de privacidade')
    end
  end
end
