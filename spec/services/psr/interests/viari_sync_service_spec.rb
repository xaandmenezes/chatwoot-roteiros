require 'rails_helper'

RSpec.describe Psr::Interests::ViariSyncService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :agent) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account, name: 'Maria Silva') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }

  it 'sends selected tour interests to the linked Viari customer record' do
    config = instance_double(Viari::Configuration, enabled?: true, namespace: 'psr-tenant')
    allow(config).to receive(:actor_for).with(user).and_return('actor-1')
    allow(Viari::Configuration).to receive(:for).with(account).and_return(config)

    ViariContactLink.create!(
      account: account,
      contact: contact,
      tenant_id: 'psr-tenant',
      viari_customer_id: 'cust-123',
      status: 'confirmed'
    )

    client = instance_double(Viari::Client)
    allow(Viari::Client).to receive(:new).with(config, 'actor-1').and_return(client)
    expect(client).to receive(:post).with(
      'cliente_editar',
      hash_including(clienteId: 'cust-123', dados: hash_including(observacoes: '[Interesses Chatwoot: Trancoso]')),
      kind_of(String)
    ).and_return([200, { 'ok' => true, 'data' => {} }])

    result = described_class.new(conversation: conversation, user: user).sync(tags: ['interesse-trancoso'])
    expect(result[:synced]).to be(true)
  end
end
