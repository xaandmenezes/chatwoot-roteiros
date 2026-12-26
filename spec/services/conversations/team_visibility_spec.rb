require 'rails_helper'

RSpec.describe Conversations::TeamVisibility do
  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento', allow_auto_assign: true) }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) do
    create(:inbox, account: account, default_team: atendimento_team, restrict_visibility_by_team: true)
  end
  let(:unrestricted_inbox) { create(:inbox, account: account, restrict_visibility_by_team: false) }

  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:atendimento_agent) { create(:user, account: account, role: :agent) }
  let(:atendimento_peer) { create(:user, account: account, role: :agent) }
  let(:pos_venda_agent) { create(:user, account: account, role: :agent) }
  let(:outsider_agent) { create(:user, account: account, role: :agent) }

  before do
    [admin, atendimento_agent, atendimento_peer, pos_venda_agent].each do |agent|
      create(:inbox_member, inbox: inbox, user: agent)
      create(:inbox_member, inbox: unrestricted_inbox, user: agent)
    end
    create(:team_member, team: atendimento_team, user: atendimento_agent)
    create(:team_member, team: atendimento_team, user: atendimento_peer)
    create(:team_member, team: pos_venda_team, user: pos_venda_agent)
  end

  describe '.allowed? and .scope' do
    let!(:atendimento_conv) { create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: atendimento_agent) }
    let!(:pos_venda_conv) { create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: nil) }
    let!(:legacy_no_team_conv) do
      conv = create(:conversation, account: account, inbox: inbox, team: atendimento_team)
      conv.update_column(:team_id, nil) # rubocop:disable Rails/SkipsModelValidations
      conv.reload
    end
    let!(:unrestricted_conv) { create(:conversation, account: account, inbox: unrestricted_inbox, team: pos_venda_team) }

    it 'allows administrators to view all conversations including teamless legacy ones' do
      [atendimento_conv, pos_venda_conv, legacy_no_team_conv, unrestricted_conv].each do |conv|
        expect(described_class.allowed?(conv, admin)).to be(true)
      end

      scoped = described_class.scope(account.conversations, admin, account)
      expect(scoped).to contain_exactly(atendimento_conv, pos_venda_conv, legacy_no_team_conv, unrestricted_conv)
    end

    it 'allows teammates in the same team and denies other teams and teamless legacy conversations' do
      expect(described_class.allowed?(atendimento_conv, atendimento_agent)).to be(true)
      expect(described_class.allowed?(atendimento_conv, atendimento_peer)).to be(true)
      expect(described_class.allowed?(pos_venda_conv, atendimento_agent)).to be(false)
      expect(described_class.allowed?(legacy_no_team_conv, atendimento_agent)).to be(false)
      expect(described_class.allowed?(atendimento_conv, outsider_agent)).to be(false)
    end

    it 'scopes listings to each non-admin agent teams plus unrestricted inboxes' do
      expect(described_class.allowed?(pos_venda_conv, pos_venda_agent)).to be(true)
      expect(described_class.allowed?(atendimento_conv, pos_venda_agent)).to be(false)
      expect(described_class.allowed?(legacy_no_team_conv, pos_venda_agent)).to be(false)

      atendimento_scope = described_class.scope(account.conversations, atendimento_agent, account)
      expect(atendimento_scope).to contain_exactly(atendimento_conv, unrestricted_conv)

      pos_venda_scope = described_class.scope(account.conversations, pos_venda_agent, account)
      expect(pos_venda_scope).to contain_exactly(pos_venda_conv, unrestricted_conv)
    end

    it 'grants visibility to a directly assigned agent even when the conversation belongs to another team' do
      pos_venda_conv.update!(assignee: atendimento_agent)

      expect(described_class.allowed?(pos_venda_conv, atendimento_agent)).to be(true)
      expect(described_class.allowed?(pos_venda_conv, atendimento_peer)).to be(false)
      expect(described_class.allowed?(pos_venda_conv, pos_venda_agent)).to be(true)

      scoped = described_class.scope(account.conversations, atendimento_agent, account)
      expect(scoped).to contain_exactly(atendimento_conv, pos_venda_conv, unrestricted_conv)
    end

    it 'defers to AssignmentAccess when PSR_RESTRICTED_INBOX_ID is configured for the same inbox' do
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect(described_class.enabled?(inbox)).to be(false)
        expect(described_class.restricted_inbox_ids(account)).to be_empty
      end
    end
  end

  describe '.recipients and .revoked_users' do
    let!(:conv) { create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: atendimento_agent) }

    it 'targets only admins, team members, and the assignee' do
      expect(described_class.recipients(conv)).to contain_exactly(admin, atendimento_agent, atendimento_peer)
    end

    it 'keeps the previous assignee shared and revokes teammates when handing off from atendimento to pos_venda' do
      conv.update!(team: pos_venda_team)

      revoked = described_class.revoked_users(conv, previous_team_id: atendimento_team.id, previous_assignee_id: atendimento_agent.id)
      expect(revoked).to contain_exactly(atendimento_peer)

      Conversations::SharedAccess.revoke!(conv, atendimento_agent.id)
      revoked_after_unshare = described_class.revoked_users(conv, candidate_user_ids: [atendimento_agent.id])
      expect(revoked_after_unshare).to contain_exactly(atendimento_agent)
    end

    it 'revokes all previous team members when handing off an unassigned conversation to pos_venda' do
      unassigned_conv = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: nil)
      unassigned_conv.update!(team: pos_venda_team)

      revoked = described_class.revoked_users(unassigned_conv, previous_team_id: atendimento_team.id)
      expect(revoked).to contain_exactly(atendimento_agent, atendimento_peer)
    end
  end
end
