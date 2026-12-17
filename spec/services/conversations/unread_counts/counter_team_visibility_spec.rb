require 'rails_helper'

RSpec.describe Conversations::UnreadCounts::Counter do
  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento', allow_auto_assign: true) }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) { create(:inbox, account: account, default_team: atendimento_team, restrict_visibility_by_team: true) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:atendimento_agent) { create(:user, account: account, role: :agent) }
  let(:pos_venda_agent) { create(:user, account: account, role: :agent) }

  before do
    [admin, atendimento_agent, pos_venda_agent].each { |agent| create(:inbox_member, inbox: inbox, user: agent) }
    create(:team_member, team: atendimento_team, user: atendimento_agent)
    create(:team_member, team: pos_venda_team, user: pos_venda_agent)
  end

  it 'counts only visible team unread conversations for non-admin agents while admins see all' do
    atendimento_conv = create(:conversation, account: account, inbox: inbox, team: atendimento_team)
    pos_venda_conv = create(:conversation, account: account, inbox: inbox, team: pos_venda_team)
    create(:message, account: account, inbox: inbox, conversation: atendimento_conv, message_type: :incoming)
    create(:message, account: account, inbox: inbox, conversation: pos_venda_conv, message_type: :incoming)

    atendimento_counts = described_class.new(account: account, user: atendimento_agent).perform
    pos_venda_counts = described_class.new(account: account, user: pos_venda_agent).perform
    admin_counts = described_class.new(account: account, user: admin).perform

    expect(atendimento_counts[:all_count]).to eq(1)
    expect(atendimento_counts[:inboxes][inbox.id.to_s]).to eq(1)
    expect(atendimento_counts[:teams][atendimento_team.id.to_s]).to eq(1)
    expect(atendimento_counts[:teams][pos_venda_team.id.to_s]).to be_nil

    expect(pos_venda_counts[:all_count]).to eq(1)
    expect(pos_venda_counts[:teams][pos_venda_team.id.to_s]).to eq(1)

    expect(admin_counts[:all_count]).to eq(2)
  end
end
