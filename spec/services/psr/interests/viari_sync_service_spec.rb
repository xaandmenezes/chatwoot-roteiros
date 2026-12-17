require 'rails_helper'

RSpec.describe Psr::Interests::ViariSyncService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :agent) }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account, name: 'Maria Silva') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }

  it 'sends selected tour interests to the linked Viari customer record' do
    customer_uuid = SecureRandom.uuid
    config = instance_double(Viari::Configuration, namespace: 'psr-tenant')
    allow(config).to receive(:binding_scope).with('psr-tenant').and_return('scope-hash-1')
    allow(config).to receive(:actor_for).with(user).and_return('actor-1')
    allow(Viari::Configuration).to receive(:for).with(account).and_return(config)

    Viari::ContactLink.create!(
      contact: contact,
      integration_scope: 'scope-hash-1',
      customer_id: customer_uuid
    )

    client = instance_double(Viari::Client)
    allow(Viari::Client).to receive(:new).with(config, 'actor-1').and_return(client)
    expect(client).to receive(:post).with(
      'cliente_editar',
      hash_including(clienteId: customer_uuid, dados: hash_including(observacoes: '[Interesses Chatwoot: Trancoso]')),
      kind_of(String)
    ).and_return([200, { 'ok' => true, 'data' => {} }])

    result = described_class.new(conversation: conversation, user: user).sync(tags: ['interesse-trancoso'])
    expect(result[:synced]).to be(true)
  end
end
