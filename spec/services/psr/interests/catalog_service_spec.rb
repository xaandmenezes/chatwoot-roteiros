require 'rails_helper'

RSpec.describe Psr::Interests::CatalogService do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account, role: :agent) }

  it 'returns default standardized Porto Seguro tour entries when unconfigured' do
    entries = described_class.list(account)

    expect(entries.pluck('slug')).to include('interesse-trancoso', 'interesse-caraiva', 'interesse-recife-de-fora')
  end

  it 'imports active products from Viari catalog and creates account labels' do
    config = instance_double(Viari::Configuration, enabled?: true)
    allow(config).to receive(:actor_for).with(user).and_return('actor-1')
    allow(Viari::Configuration).to receive(:for).with(account).and_return(config)

    client = instance_double(Viari::Client)
    allow(Viari::Client).to receive(:new).with(config, 'actor-1').and_return(client)
    allow(client).to receive(:get).with('catalogo').and_return(
      [200, { 'ok' => true, 'data' => { 'produtos' => [
        { 'id' => 'prod-1', 'nome' => 'Passeio Ilha dos Aquários', 'ativo' => true },
        { 'id' => 'prod-2', 'nome' => 'Inativo', 'ativo' => false }
      ] } }]
    )

    result = described_class.import_from_viari!(account: account, user: user)

    expect(result[:imported_count]).to eq(1)
    expect(result[:catalog].pluck('slug')).to include('interesse-passeio-ilha-dos-aquarios')
    expect(account.labels.pluck(:title)).to include('interesse-passeio-ilha-dos-aquarios')
  end
end
