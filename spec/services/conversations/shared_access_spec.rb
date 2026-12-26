require 'rails_helper'

RSpec.describe Conversations::SharedAccess do
  let(:account) { create(:account) }
  let(:sales_team) { create(:team, account: account, name: 'vendas', allow_auto_assign: true) }
  let(:post_sale_team) { create(:team, account: account, name: 'pós-venda', allow_auto_assign: false) }
  let(:inbox) { create(:inbox, account: account, default_team: sales_team, restrict_visibility_by_team: true) }
  let(:unrestricted_inbox) { create(:inbox, account: account, restrict_visibility_by_team: false) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:sales_agent) { create(:user, account: account, role: :agent) }
  let(:sales_peer) { create(:user, account: account, role: :agent) }
  let(:post_sale_agent) { create(:user, account: account, role: :agent) }

  before do
    [admin, sales_agent, sales_peer, post_sale_agent].each do |agent|
      create(:inbox_member, inbox: inbox, user: agent)
      create(:inbox_member, inbox: unrestricted_inbox, user: agent)
    end
    create(:team_member, team: sales_team, user: sales_agent)
    create(:team_member, team: sales_team, user: sales_peer)
    create(:team_member, team: post_sale_team, user: post_sale_agent)
    Current.account = account
  end

  after do
    Current.account = nil
  end

  describe 'explicit co-responsible visibility and Minhas tab' do
    let!(:conversation) { create(:conversation, account: account, inbox: inbox, team: post_sale_team, assignee: post_sale_agent) }

    it 'grants simultaneous access across TeamVisibility, ConversationFinder, and FilterService' do
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(false)

      described_class.grant!(conversation, sales_agent.id)

      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(true)
      expect(Conversations::TeamVisibility.recipients(conversation)).to include(sales_agent, post_sale_agent, admin)

      finder_result = ConversationFinder.new(sales_agent, { assignee_type: 'me', status: 'open' }).perform
      expect(finder_result[:conversations]).to include(conversation)
      expect(finder_result[:count][:mine_count]).to eq(1)

      participating_result = ConversationFinder.new(
        sales_agent,
        { conversation_type: 'participating', assignee_type: 'all', status: 'open' }
      ).perform
      expect(participating_result[:conversations]).to include(conversation)
    end

    it 'includes shared conversations in FilterService mine_count and revokes cleanly when removed' do
      described_class.grant!(conversation, sales_agent.id)

      filter_params = {
        payload: [
          {
            attribute_key: 'status',
            filter_operator: 'equal_to',
            values: ['open'],
            query_operator: nil,
            custom_attribute_type: ''
          }.with_indifferent_access
        ]
      }
      filtered = Conversations::FilterService.new(filter_params, sales_agent, account).perform
      expect(filtered[:count][:mine_count]).to eq(1)

      described_class.revoke!(conversation, sales_agent.id)

      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(false)
      after_revoke = ConversationFinder.new(sales_agent, { assignee_type: 'me', status: 'open' }).perform
      expect(after_revoke[:conversations]).not_to include(conversation)
      expect(after_revoke[:count][:mine_count]).to eq(0)
    end

    it 'grants simultaneous access in PSR_RESTRICTED_INBOX_ID pilot inboxes' do
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect(Conversations::AssignmentAccess.allowed?(conversation, sales_agent)).to be(false)

        described_class.grant!(conversation, sales_agent.id)

        expect(Conversations::AssignmentAccess.allowed?(conversation, sales_agent)).to be(true)
        expect(Conversations::AssignmentAccess.scope(account.conversations, sales_agent, account)).to include(conversation)
        expect(Conversations::AssignmentRecipients.users(conversation)).to include(sales_agent, post_sale_agent)

        described_class.revoke!(conversation, sales_agent.id)
        expect(Conversations::AssignmentAccess.allowed?(conversation, sales_agent)).to be(false)
      end
    end
  end

  describe 'Sales <-> Post-Sale handoffs and normal sales transfers' do
    it 'does not keep the previous salesperson and revokes prior co-responsibles when transferring to post-sale' do
      conversation = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: sales_agent)
      described_class.grant!(conversation, sales_peer.id)

      conversation.update!(team: post_sale_team, assignee: post_sale_agent)

      expect(described_class.shared_with?(conversation, sales_agent)).to be(false)
      expect(described_class.shared_with?(conversation, sales_peer)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_peer)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, post_sale_agent)).to be(true)
    end

    it 'allows post-sale to manually add a salesperson afterwards and keeps them when reassigning within post-sale' do
      other_post_sale_agent = create(:user, account: account, role: :agent)
      create(:inbox_member, inbox: inbox, user: other_post_sale_agent)
      create(:team_member, team: post_sale_team, user: other_post_sale_agent)
      conversation = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: sales_agent)

      conversation.update!(team: post_sale_team, assignee: post_sale_agent)
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(false)

      described_class.grant!(conversation, sales_agent.id)
      conversation.update!(assignee: other_post_sale_agent)

      expect(described_class.shared_with?(conversation, sales_agent)).to be(true)
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(true)
      expect(Conversations::TeamVisibility.allowed?(conversation, other_post_sale_agent)).to be(true)
    end

    it 'does not auto-share the previous post-sale assignee when returning to sales' do
      conversation = create(:conversation, account: account, inbox: inbox, team: post_sale_team, assignee: post_sale_agent)

      conversation.update!(team: sales_team, assignee: sales_agent)

      expect(described_class.shared_with?(conversation, post_sale_agent)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, post_sale_agent)).to be(false)
      expect(Conversations::TeamVisibility.allowed?(conversation, sales_agent)).to be(true)
    end

    it 'revokes previous assignee shared_access on normal transfer between salespeople' do
      conversation = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: sales_agent)
      described_class.grant!(conversation, sales_agent.id)

      conversation.update!(assignee: sales_peer)

      expect(described_class.shared_with?(conversation, sales_agent)).to be(false)
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect(Conversations::AssignmentAccess.allowed?(conversation, sales_agent)).to be(false)
        expect(Conversations::AssignmentAccess.allowed?(conversation, sales_peer)).to be(true)
      end
    end
  end

  describe '.visible_participants' do
    it 'hides historical non-shared non-assignees on restricted inboxes but keeps all on unrestricted inboxes' do
      restricted_conv = create(:conversation, account: account, inbox: inbox, team: post_sale_team, assignee: post_sale_agent)
      create(:conversation_participant, conversation: restricted_conv, user: sales_peer, shared_access: false)
      described_class.grant!(restricted_conv, sales_agent.id)

      visible_restricted = described_class.visible_participants(restricted_conv).pluck(:user_id)
      expect(visible_restricted).to include(sales_agent.id)
      expect(visible_restricted).not_to include(sales_peer.id)

      unrestricted_conv = create(:conversation, account: account, inbox: unrestricted_inbox, assignee: post_sale_agent)
      create(:conversation_participant, conversation: unrestricted_conv, user: sales_peer, shared_access: false)

      expect(described_class.visible_participants(unrestricted_conv).pluck(:user_id)).to include(sales_peer.id)
    end
  end
end
