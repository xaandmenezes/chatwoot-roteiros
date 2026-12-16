require 'rails_helper'

RSpec.describe SearchService do
  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento') }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) { create(:inbox, account: account, default_team: atendimento_team, restrict_visibility_by_team: true) }
  let(:atendimento_agent) { create(:user, account: account, role: :agent) }
  let(:pos_venda_agent) { create(:user, account: account, role: :agent) }

  before do
    Current.account = account
    [atendimento_agent, pos_venda_agent].each { |agent| create(:inbox_member, inbox: inbox, user: agent) }
    create(:team_member, team: atendimento_team, user: atendimento_agent)
    create(:team_member, team: pos_venda_team, user: pos_venda_agent)
  end

  after do
    Current.reset
  end

  it 'restricts conversation and message search results to visible teams' do
    contact_at = create(:contact, account: account, name: 'Cliente Passeio Alpha')
    contact_pv = create(:contact, account: account, name: 'Cliente Passeio Beta')
    at_conv = create(:conversation, account: account, inbox: inbox, contact: contact_at, team: atendimento_team)
    pv_conv = create(:conversation, account: account, inbox: inbox, contact: contact_pv, team: pos_venda_team)
    at_msg = create(:message, account: account, inbox: inbox, conversation: at_conv, content: 'Voucher Passeio Especial')
    pv_msg = create(:message, account: account, inbox: inbox, conversation: pv_conv, content: 'Voucher Passeio Especial')

    at_results = described_class.new(current_user: atendimento_agent, current_account: account, params: { q: 'Passeio' }, search_type: 'all').perform
    pv_results = described_class.new(current_user: pos_venda_agent, current_account: account, params: { q: 'Passeio' }, search_type: 'all').perform

    expect(at_results[:conversations]).to contain_exactly(at_conv)
    expect(at_results[:messages]).to contain_exactly(at_msg)
    expect(pv_results[:conversations]).to contain_exactly(pv_conv)
    expect(pv_results[:messages]).to contain_exactly(pv_msg)
  end
end
