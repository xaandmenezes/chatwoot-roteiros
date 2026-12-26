require 'rails_helper'

RSpec.describe Viari::PostSaleService do
  subject(:service) do
    described_class.new(
      account: account,
      user: pos_venda_agent,
      configuration: configuration,
      viari_actor: 'actor-1',
      tenant_id: 'tenant-1'
    )
  end

  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento', allow_auto_assign: true) }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) { create(:inbox, account: account, default_team: atendimento_team, restrict_visibility_by_team: true) }
  let(:pos_venda_agent) { create(:user, account: account, role: :agent) }
  let(:configuration) { instance_double(Viari::Configuration) }
  let(:client) { instance_double(Viari::Client) }
  let(:matcher) { instance_double(Viari::PostSaleMatcher) }

  before do
    create(:inbox_member, inbox: inbox, user: pos_venda_agent)
    create(:team_member, team: pos_venda_team, user: pos_venda_agent)
    allow(Viari::Client).to receive(:new).and_return(client)
    allow(Viari::PostSaleMatcher).to receive(:new).and_return(matcher)
  end

  describe '#claim_conversation!' do
    it 'moves a conversation from atendimento to pos_venda when claimed by a post-sale agent' do
      conversation = create(:conversation, account: account, inbox: inbox, team: atendimento_team)

      result = service.claim_conversation!(conversation)

      expect(conversation.reload.team_id).to eq(pos_venda_team.id)
      expect(result[:team_id]).to eq(pos_venda_team.id)
    end

    it 'revokes the previous sales assignee and prior co-responsibles when claiming a conversation' do
      sales_agent = create(:user, account: account, role: :agent)
      co_responsible = create(:user, account: account, role: :agent)
      [sales_agent, co_responsible].each do |agent|
        create(:inbox_member, inbox: inbox, user: agent)
        create(:team_member, team: atendimento_team, user: agent)
      end
      conversation = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: sales_agent)
      Conversations::SharedAccess.grant!(conversation, co_responsible.id)

      service.claim_conversation!(conversation)

      expect(conversation.reload.team_id).to eq(pos_venda_team.id)
      expect(Conversations::SharedAccess.shared_with?(conversation, sales_agent)).to be(false)
      expect(Conversations::SharedAccess.shared_with?(conversation, co_responsible)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, co_responsible)).to be(false)
    end

    it 'raises NotAuthorizedError when the user is not a member of the conversation inbox' do
      other_inbox = create(:inbox, account: account, restrict_visibility_by_team: true)
      conversation = create(:conversation, account: account, inbox: other_inbox, team: atendimento_team)

      expect { service.claim_conversation!(conversation) }.to raise_error(Pundit::NotAuthorizedError)
    end
  end
end
