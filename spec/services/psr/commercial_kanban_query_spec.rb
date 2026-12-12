# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Psr::CommercialKanbanQuery do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:other_inbox) { create(:channel_api, account: account).inbox }
  let(:team) { create(:team, account: account, name: 'Atendimento/Vendas') }
  let(:other_team) { create(:team, account: account, name: 'Pós-venda') }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:admin) { create(:user, account: account, role: :administrator) }

  let(:maria) { create(:contact, account: account, name: 'Maria Floripa', phone_number: '+5548999991111') }
  let(:joao) { create(:contact, account: account, name: 'João Gramado', phone_number: '+5554988882222') }

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
    other_inbox.inbox_members.create!(user: other_agent)
    create(:team_member, team: team, user: agent)
    create(:team_member, team: team, user: other_agent)
    create(:team_member, team: other_team, user: other_agent)
  end

  describe '#call' do
    context 'with multiple conversations and filters' do
      let!(:fixtures) do
        Psr::CommercialSetupService.ensure_default_funnel_stages!(account)
        inactive_stage = Psr::FunnelStage.create!(account: account, name: 'Arquivada', slug: 'arquivada', active: false, position: 9)
        open_hot = create(
          :conversation,
          account: account, inbox: inbox, team: team, contact: maria, assignee: agent,
          status: :open, psr_funnel_stage: inactive_stage,
          custom_attributes: { 'temperatura_lead' => 'muito quente' }
        )
        create(:message, account: account, inbox: inbox, conversation: open_hot, message_type: :incoming, content: 'Quero passeio em Búzios')
        create(:message, account: account, inbox: inbox, conversation: open_hot, message_type: :activity, content: 'Atribuído a agente')

        pending_warm = create(
          :conversation,
          account: account, inbox: inbox, team: other_team, contact: joao, assignee: nil,
          status: :pending, custom_attributes: { 'temperatura_lead' => 'morno' }
        )
        create(:message, account: account, inbox: inbox, conversation: pending_warm, message_type: :activity, content: 'segredo-atividade')

        resolved_other = create(
          :conversation,
          account: account, inbox: other_inbox, team: other_team, contact: joao, assignee: other_agent,
          status: :resolved, custom_attributes: { 'temperatura_lead' => 'quente' }
        )
        create(:message, account: account, inbox: other_inbox, conversation: resolved_other, message_type: :outgoing, content: 'Pacote fechado')

        snoozed_conv = create(
          :conversation,
          account: account, inbox: inbox, team: team, contact: maria, assignee: other_agent,
          status: :snoozed, custom_attributes: { 'temperatura_lead' => 'quente' }
        )
        {
          inactive_stage: inactive_stage, open_hot: open_hot, pending_warm: pending_warm,
          resolved_other: resolved_other, snoozed_conv: snoozed_conv
        }
      end

      it 'filters by status and includes inactive stages with last non-activity message' do
        query = described_class.new(account: account, user: admin)
        default_res = query.call
        expect(default_res[:conversations].pluck(:id)).to eq([fixtures[:open_hot].display_id])
        expect(default_res[:conversations].first[:last_message][:content]).to eq('Quero passeio em Búzios')
        expect(default_res[:stages].any? { |s| s[:id] == fixtures[:inactive_stage].id && s[:active] == false }).to be(true)
        expect(query.call(status: 'invalid_status')[:conversations].pluck(:id)).to eq([fixtures[:open_hot].display_id])
        expect(query.call(status: 'pending')[:conversations].pluck(:id)).to eq([fixtures[:pending_warm].display_id])
        expect(query.call(status: 'snoozed')[:conversations].pluck(:id)).to eq([fixtures[:snoozed_conv].display_id])
        expect(query.call(status: 'resolved')[:conversations].pluck(:id)).to eq([fixtures[:resolved_other].display_id])
      end

      it 'filters by status=all, temperature, assignee_id, inbox_id, and team_id' do
        query = described_class.new(account: account, user: admin)
        expect(query.call(status: 'all')[:conversations].pluck(:id)).to contain_exactly(
          fixtures[:open_hot].display_id, fixtures[:pending_warm].display_id,
          fixtures[:resolved_other].display_id, fixtures[:snoozed_conv].display_id
        )
        expect(query.call(status: 'all', temperature: ' Muito Quente ')[:conversations].pluck(:id)).to eq([fixtures[:open_hot].display_id])
        expect(query.call(status: 'all', assignee_id: 'unassigned')[:conversations].pluck(:id)).to eq([fixtures[:pending_warm].display_id])
        expect(query.call(status: 'all', assignee_id: other_agent.id)[:conversations].pluck(:id)).to contain_exactly(
          fixtures[:resolved_other].display_id, fixtures[:snoozed_conv].display_id
        )
        expect(query.call(status: 'all', inbox_id: other_inbox.id)[:conversations].pluck(:id)).to eq([fixtures[:resolved_other].display_id])
        expect(query.call(status: 'all', team_id: team.id)[:conversations].pluck(:id)).to contain_exactly(
          fixtures[:open_hot].display_id, fixtures[:snoozed_conv].display_id
        )
      end

      it 'searches by contact name, phone, and non-activity message content while ignoring activity messages' do
        query = described_class.new(account: account, user: admin)
        expect(query.call(status: 'all', q: 'Floripa')[:conversations].pluck(:id)).to contain_exactly(
          fixtures[:open_hot].display_id, fixtures[:snoozed_conv].display_id
        )
        expect(query.call(status: 'all', q: '988882222')[:conversations].pluck(:id)).to contain_exactly(
          fixtures[:pending_warm].display_id, fixtures[:resolved_other].display_id
        )
        expect(query.call(status: 'all', q: 'Búzios')[:conversations].pluck(:id)).to eq([fixtures[:open_hot].display_id])
        expect(query.call(status: 'all', q: 'segredo-atividade')[:conversations]).to be_empty
      end
    end

    it 'enforces PSR_RESTRICTED_INBOX_ID, supervisor access, and accessible inboxes in meta' do
      mine = create(:conversation, account: account, inbox: inbox, assignee: agent, status: :open)
      colleague = create(:conversation, account: account, inbox: inbox, assignee: other_agent, status: :open)
      other_inbox_conv = create(:conversation, account: account, inbox: other_inbox, assignee: other_agent, status: :open)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        agent_res = described_class.new(account: account, user: agent).call
        expect(agent_res[:conversations].pluck(:id)).to eq([mine.display_id])
        expect(agent_res[:meta][:inboxes].pluck(:id)).to eq([inbox.id])

        inbox.inbox_members.find_by!(user: agent).update!(supervisor: true)
        supervisor_res = described_class.new(account: account, user: agent).call
        expect(supervisor_res[:conversations].pluck(:id)).to contain_exactly(mine.display_id, colleague.display_id)
        expect(supervisor_res[:conversations].pluck(:id)).not_to include(other_inbox_conv.display_id)

        admin_res = described_class.new(account: account, user: admin).call
        expect(admin_res[:conversations].pluck(:id)).to contain_exactly(mine.display_id, colleague.display_id, other_inbox_conv.display_id)
        expect(admin_res[:meta][:inboxes].pluck(:id)).to contain_exactly(inbox.id, other_inbox.id)
      end
    end
  end
end
