require 'rails_helper'

RSpec.describe Contacts::PiiVisibility do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:pj_agent) { create(:user, account: account, role: :agent) }
  let(:post_sale_agent) { create(:user, account: account, role: :agent) }
  let(:pj_team) { create(:team, account: account, name: 'atendimento pj', hide_contact_phone: true) }
  let(:post_sale_team) { create(:team, account: account, name: 'pos venda', hide_contact_phone: false) }

  before do
    Current.reset
    create(:team_member, team: pj_team, user: admin)
    create(:team_member, team: pj_team, user: pj_agent)
    create(:team_member, team: post_sale_team, user: post_sale_agent)
  end

  after { Current.reset }

  describe '.can_view_phone?' do
    it 'allows administrators even when belonging to a restricted team' do
      expect(described_class.can_view_phone?(user: admin, account: account)).to be(true)
    end

    it 'blocks agents belonging to a team with hide_contact_phone enabled' do
      expect(described_class.can_view_phone?(user: pj_agent, account: account)).to be(false)
    end

    it 'allows agents belonging only to unrestricted teams' do
      expect(described_class.can_view_phone?(user: post_sale_agent, account: account)).to be(true)
    end

    it 'fails closed if an agent belongs to both a restricted and unrestricted team' do
      create(:team_member, team: post_sale_team, user: pj_agent)
      expect(described_class.can_view_phone?(user: pj_agent, account: account)).to be(false)
    end
  end

  describe '.restricted_pubsub_tokens' do
    it 'returns only non-admin restricted team member tokens' do
      tokens = [admin.pubsub_token, pj_agent.pubsub_token, post_sale_agent.pubsub_token]
      restricted = described_class.restricted_pubsub_tokens(tokens: tokens, account_id: account.id)

      expect(restricted).to contain_exactly(pj_agent.pubsub_token)
    end
  end
end
